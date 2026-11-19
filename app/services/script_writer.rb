# Writes a project's narration script as a list of scenes: short paragraphs, each one shot of the
# video. When the Director is on, the topic is researched on Wikipedia first (or the stored
# research is reused while the brief is unchanged) and a strong model writes from those facts,
# naming things that can be shown. If research or that model fails, the cheap model writes from
# the brief alone. The project's VideoType sets the script's structure and ending. Saves the next
# Script version and records its cost.
class ScriptWriter
  # %{type}, %{structure} and %{ending} come from the project's VideoType.
  SYSTEM_PROMPT = <<~PROMPT.freeze
    You write narration scripts for faceless YouTube videos of one kind: %{type}. The script will be read aloud by a synthetic voice, so write for the ear: short, clear sentences and natural rhythm.

    Structure:
    %{structure}- Length: about 150 words per minute of the requested target length.
    - Ending: %{ending}

    Output rules:
    - Plain narration text only, in short paragraphs separated by blank lines. Each paragraph is one
      shot of the video, shown with one picture: one or two sentences, about 15 to 35 words, about
      one subject.
    - No titles, headings, scene directions, camera notes, sound cues, speaker labels, timestamps, or markdown.
    - Match the requested tone.
  PROMPT

  RESEARCH_RULES = <<~PROMPT.freeze

    Research rules:
    - Stay on what the brief asks for. Background and what came after get a sentence or two, not
      paragraphs of their own.
    - Write between the minimum and maximum word counts given, in about the number of paragraphs
      given. Do not exceed the maximum.
    - Tell each moment once. Don't retell an event already narrated, and don't end with a recap.
    - Never describe pictures or footage ("images showed ..."): narrate what happened.
    - Use only the facts in the research below. When the brief disagrees with the research (a date,
      a detail), follow the research. Attribute uncertain items ("according to ...") or leave them out.
    - Every paragraph names at least one concrete visual subject from the research (a person, place,
      ship, building, object, document or event, with the year when it matters), so every shot can
      be shown.
    - No "As we reflect", no "stay to the end", no calls to like or subscribe.
    - Follow the creator's instructions when they are given.
    - Attributed stories: tell them as what the person said ("Ronaldo has said that ..."), not as
      plain fact.
    - When the brief's story is marked unverified, still tell that story, framed as what is told
      ("The story goes that ..."), in a sentence or two. Do not spend paragraphs proving or
      disproving it, and do not fill the length with unrelated background.
  PROMPT

  # Paragraphs are counted more reliably than words, so the length is also given as paragraphs.
  WORDS_PER_PARAGRAPH = 25

  # The catalog's pictures listed for the script, so the story is told through moments that can be shown.
  MAX_PICTURES_LISTED = 250

  # A script longer than the prompt's maximum (10% over its target) is shortened once.
  MAX_LENGTH_RATIO = 1.1
  SHORTEN_PROMPT = <<~PROMPT.freeze
    Shorten this narration script to the word count given. Keep the hook, the story's order, the
    facts and the names of the people, places and things it shows; cut repetition, background and
    side stories first. Keep the short paragraphs (one or two sentences each) separated by blank
    lines. Return only the shortened script.
  PROMPT

  def write(project)
    research = research_for(project)
    result = (research && write_from_research(project, research)) || write_from_brief(project)

    project.transaction do
      project.api_usages.create!(provider: result.provider, operation: "script", units: result.total_tokens,
                                 cost_usd: result.cost_usd)
      project.scripts.create!(body: result.text, version: project.next_script_version)
    end
  end

  private
    def write_from_brief(project)
      Ai::TextGenerator.new.call(system_prompt: system_prompt_for(project), user_prompt: user_prompt_for(project))
    end

    def write_from_research(project, research)
      writer = Ai::ResearchGenerator.new(model: script_model)
      results = [ writer.call(instructions: system_prompt_for(project) + RESEARCH_RULES, input: research_prompt_for(project, research),
                              effort: "low") ]
      if results.first.text.split.size > project.target_word_count * MAX_LENGTH_RATIO
        results << writer.call(instructions: SHORTEN_PROMPT, effort: "low",
                               input: "Word count: about #{project.target_word_count}\n\n#{results.first.text}")
      end
      Ai::TextGenerator::Result.new(text: results.last.text, provider: results.last.provider, model: results.last.model,
                                    total_tokens: results.sum(&:total_tokens), cost_usd: results.sum(&:cost_usd))
    rescue Ai::OutOfCredits
      raise
    rescue Ai::Error => e
      Rails.logger.warn("Script from research failed for project #{project.id}: #{e.message}; writing from the brief")
      nil
    end

    def system_prompt_for(project)
      type = project.video_type
      format(SYSTEM_PROMPT, type: type.name.downcase, structure: type.structure_for(project.target_length_minutes), ending: type.ending)
    end

    def script_model
      ENV["OPENAI_SCRIPT_MODEL"].presence || ENV.fetch("OPENAI_DIRECTOR_MODEL", Ai::ResearchGenerator::DEFAULT_MODEL)
    end

    # The stored research while the brief is unchanged, else new research (saved on the project).
    # nil when the Director is off or research failed.
    def research_for(project)
      return unless Ai::Director.enabled?

      key = Ai::Researcher.key_for(project)
      stored = project.settings["research"]
      return stored if stored.is_a?(Hash) && stored["key"] == key

      research = Ai::Researcher.new.call(project)
      project.api_usages.create!(provider: Ai::ResearchGenerator::PROVIDER, operation: "research",
                                 units: research.total_tokens, cost_usd: research.cost_usd)
      if research.dropped_articles.any?
        Rails.logger.info("Research named articles that don't exist for project #{project.id}: #{research.dropped_articles.inspect}")
      end
      project.update!(settings: project.settings.merge("research" => research.to_settings(key)))
      project.settings["research"]
    rescue Ai::OutOfCredits
      raise
    rescue Ai::Error => e
      Rails.logger.warn("Research failed for project #{project.id}: #{e.message}; writing the script from the brief")
      nil
    end

    def user_prompt_for(project)
      lines = [ "Video type: #{project.video_type.name}", "Brief: #{project.prompt}", "Tone: #{project.tone}",
                "Target length: #{project.target_length_minutes} minutes (about #{project.target_word_count} words)" ]
      lines << "The creator's instructions: #{project.instructions}" if project.instructions.present?
      lines.join("\n")
    end

    def research_prompt_for(project, research)
      subjects = Array(research["visual_subjects"]).map do |subject|
        "- #{subject["name"]} (#{[ subject["kind"], subject["year"] ].compact.join(", ")})"
      end
      words = project.target_word_count
      lines = [ user_prompt_for(project), "Word count: between #{(words * 0.9).round} and #{(words * 1.1).round} words, " \
                                          "in about #{(words / WORDS_PER_PARAGRAPH.to_f).round} paragraphs." ]
      lines << "\nResearch facts:\n#{Array(research["facts"]).map { |fact| "- #{fact}" }.join("\n")}"
      lines << "\nVisual subjects:\n#{subjects.join("\n")}"
      check = research["story_check"]
      lines << "\nThe brief's story: #{check["status"]}. #{check["note"]}".rstrip if check.is_a?(Hash) && check["status"].present?
      lines << pictures_prompt(project)
      lines << "\nUncertain (attribute or leave out):\n#{research["uncertain"].map { |item| "- #{item}" }.join("\n")}" if Array(research["uncertain"]).any?
      lines.compact.join("\n")
    end

    # The usable pictures of the project's media catalog (see Ai::MediaCatalog), or nil without one.
    def pictures_prompt(project)
      pictures = Array(project.settings["catalog"]).select { |picture| picture["usable"] }.first(MAX_PICTURES_LISTED)
      return if pictures.empty?

      listed = pictures.map { |picture| "- #{picture["shows"]}#{" (#{picture["year"]})" if picture["year"].present?}" }
      "\nPictures the video has (tell the story so most paragraphs can show one of these; a moment with no " \
        "picture is shown with an illustration, so don't leave out key moments for lack of one):\n#{listed.join("\n")}"
    end
end
