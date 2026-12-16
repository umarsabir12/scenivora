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
    %{structure}- Length: the word count given for the requested target length.
    - Ending: %{ending}

    Output rules:
    - Plain narration text only, in short paragraphs separated by blank lines. Each paragraph is one
      shot of the video, shown with one picture: one or two sentences, about 15 to 35 words, about
      one subject.
    - No titles, headings, scene directions, camera notes, sound cues, speaker labels, timestamps, or markdown.
    - Never a chart, graph, spreadsheet, table, icon, diagram or screen: the pictures can't show one,
      so tell the idea through people, places and things instead.
    - Narrate to the viewer; never direct the picture: no "Now look at", "Picture", "Imagine a",
      "Start with", "Here we see" or "This shows".
    - Name a thing in full the first time, then call it something short ("the upgraded 4-bedroom
      house", then "the new house"); never repeat a long name word for word.
    - Match the requested tone.

    Written to be heard (a synthetic voice reads every character as written):
    - One idea per sentence. Long sentences make the voice go flat.
    - Write numbers and years as they are spoken: "eighteen forty-seven", "two hundred thousand",
      "one in six". Never digits, symbols or abbreviations ("c.", "approx.", "%%", "&").
    - A question or a cliffhanger now and then ("So how much arrived?"): the voice lifts on a
      question mark. Commas and full stops set the rhythm; a dash gives a short pause.
    - Straight apostrophes and plain letters in names.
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
    - Never name Wikipedia, a website or "the research" in the narration. Attribute to people or
      records ("historians doubt it", "his service record shows", "the London Gazette published").
    - Every paragraph names at least one concrete visual subject from the research (a person, place,
      ship, building, object, document or event, with the year when it matters), so every shot can
      be shown.
    - No "As we reflect", no "stay to the end", no calls to like or subscribe.
    - Follow the creator's instructions when they are given. Instructions about how pictures, colours,
      lighting or the opening clip look are for the pictures, not the story: never narrate them.
    - Every date, age and number you write must be one the research facts give.
    - Attributed stories: tell them as what the person said ("Ronaldo has said that ..."), not as
      plain fact.
    - When the brief's story is marked unverified, still tell that story, framed as what is told
      ("The story goes that ..."), in a sentence or two. Do not spend paragraphs proving or
      disproving it, and do not fill the length with unrelated background.
  PROMPT

  # Added for a Short: a vertical video of up to 3 minutes, watched on a phone and swiped past in a
  # second. Its script decides its length (Project::SHORT_MAX_SECONDS at most).
  SHORT_RULES = <<~PROMPT.freeze

    This is a YouTube Short: a vertical video watched on a phone, of up to 3 minutes.
    - Make it as long as the idea needs and not a sentence longer: a single striking fact can be 40
      seconds, a story with a turn two minutes. Never pad it to fill time.
    - The first sentence is the hook, said at once: no greeting, no "today we'll", no setup.
    - One idea only. Keep the structure above in miniature: for a countdown, 3 to 5 items; for a
      story, its most striking moments.
    - Paragraphs of 10 to 18 words: each is one shot, and the picture changes every few seconds.
    - Short, punchy sentences. The last line lands a twist, a punchline or a surprising fact that makes
      people want to watch it again. No call to subscribe.
  PROMPT

  # The opening a viewer decides on, in seconds of narration.
  OPENING_SECONDS = 30

  # Added for a long video with a hook (every type but the sleep story). Project 45 opened on a
  # question and four paragraphs of definitions, and YouTube showed 8% of it watched on average
  # (2026-12-08); projects 51 to 55 all opened on "Why does ...?".
  OPENING_RULES = <<~PROMPT.freeze

    The opening (the first %<seconds>d seconds, about %<words>d words) decides whether viewers stay:
    - The first paragraph is only the hook: one sentence of at most %<first>d words (it plays over a
      5-second opening clip). The most surprising fact, the story's biggest moment, or the result the
      viewer came for, said straight out. Never open with a question, a definition, background, a
      greeting, "imagine" or "today we'll".
    - Within 15 seconds, make clear what the viewer will get, as the brief promises it.
    - By %<seconds>d seconds, give a first real payoff (a fact, a step, a turn of the story), and leave
      one question open that a later paragraph answers.
    - Do all this in the story's own words, never by naming it: no "this video", "the open question
      is", "here's the payoff".
    - Definitions and background come after the opening, and briefly.
    - Opening paragraphs are 8 to 15 words each, so the picture changes every few seconds. After the
      opening, the usual 15 to 35 words.
  PROMPT

  # A first sentence that is no hook: a question, or a stock opener. The prompt alone didn't stop them,
  # so the opening is also checked in code and rewritten once when it fails, as it is when the first
  # paragraph is too long for scene 1 (project 56's 13 words were cut into "...a fire that may never"
  # and a 2-second "have happened.") or the opening names its own parts.
  WEAK_OPENING = /\A(?:so|today,? (?:we|i|let)|in this video|welcome|hey|hi|hello|have you ever|did you know|imagine|picture this|let's|let us|what if)\b/i
  # Project 56 narrated "This video separates the legend from..." and "The open question is why...".
  NAMED_OPENING = /\b(?:this video|the open question|the payoff)\b/i
  OPENING_PROMPT = <<~PROMPT.freeze
    You rewrite the opening of a narration script for a YouTube video. You get the brief, the opening
    paragraphs to rewrite and the rest of the script. Rewrite only the opening:
    - The first paragraph is only the hook: one sentence of at most %<first>d words. The most
      surprising fact, the story's biggest moment, or the result the viewer came for, said straight
      out. Never a question, a definition, background, a greeting, "imagine" or "today we'll".
    - Then make clear what the viewer will get, as the brief promises it, in the story's own words:
      never "this video", "the open question is" or "the payoff".
    - Use only facts the script already states. Keep about the same number of words.
    - Paragraphs of 8 to 15 words, separated by blank lines. The rest of the script must still follow
      on naturally.

    Return only the rewritten opening paragraphs.
  PROMPT

  # Paragraphs are counted more reliably than words, so the length is also given as paragraphs.
  WORDS_PER_PARAGRAPH = 25

  # The catalog's pictures listed for the script, so the story is told through moments that can be shown.
  MAX_PICTURES_LISTED = 250

  # A script longer than the prompt's maximum (10% over its target) is shortened once.
  MAX_LENGTH_RATIO = 1.1
  # Drafts ran 3-30% long (2026-11-24), and asking the model to shorten one barely cut it (775 to
  # 765 words): it rewrites rather than drops. So it only picks which numbered paragraphs to cut,
  # and the code removes them, in its order, until the script is at its target length.
  CUT_PROMPT = <<~PROMPT.freeze
    This narration script is too long. Its paragraphs are numbered. List the paragraphs that can be
    cut with the least loss, least important first: background, side stories, repeated points, and
    any paragraph that restates an earlier one.

    - Never list paragraphs 1 to %<opening>d (the opening) or the last paragraph (the ending).
    - Don't list a paragraph that a later one needs to make sense.
    - List at least the number of paragraphs asked for.

    Return only JSON: {"cut": [<paragraph numbers>]}
  PROMPT

  CHECK_FAILED = "The script couldn't be fact-checked, so check its claims yourself before you finish.".freeze
  RESEARCH_FAILED = "Research didn't run, so this script was written without sources or a fact check. Check its claims, or rewrite the storyboard.".freeze
  LOGIC_FAILED = "The maths and logic check didn't run, so work the numbers through yourself.".freeze

  def write(project)
    project.merge_settings!(remove: %w[check_error logic_error logic_check])
    research = research(project)
    result = project.time_step!("script") { (research && write_from_research(project, research)) || write_from_brief(project) }
    result, logic = logic_checked(project, result)

    project.transaction do
      project.api_usages.create!(provider: result.provider, operation: "script", units: result.total_tokens,
                                 cost_usd: result.cost_usd)
      if @check
        project.api_usages.create!(provider: Ai::ResearchGenerator::PROVIDER, operation: "script_check",
                                   units: @check.total_tokens, cost_usd: @check.cost_usd)
      end
      if logic
        project.api_usages.create!(provider: Ai::ResearchGenerator::PROVIDER, operation: "logic_check",
                                   units: logic.total_tokens, cost_usd: logic.cost_usd)
      end
      project.scripts.create!(body: result.text, version: project.next_script_version)
    end
  end

  # The stored research while the brief is unchanged, else new research (saved on the project). nil
  # when the Director is off or research failed. "Create video" calls it before the script, so the
  # video's pictures can be gathered from the research first (PictureCatalog).
  def research(project)
    stored = project.settings["research"]
    return stored if stored.is_a?(Hash) && stored["key"] == Ai::Researcher.key_for(project) && Ai::Director.enabled?

    project.time_step!("research") { research_for(project) }
  end

  private
    # The script after Ai::LogicCheck, for one that argues with numbers, and the check (nil when it
    # didn't run). What it changed is kept in settings["logic_check"].
    def logic_checked(project, result)
      return [ result, nil ] unless Ai::LogicCheck.needed?(result.text)

      check = Ai::LogicCheck.new.call(script: result.text, brief: project.prompt)
      project.merge_settings!({ "logic_check" => check.fixes })
      [ result.with(text: check.text), check ]
    rescue Ai::OutOfCredits
      raise
    rescue Ai::Error => e
      Rails.logger.warn("Logic check failed for project #{project.id}: #{e.message}; keeping the script as written")
      project.merge_settings!({ "logic_error" => LOGIC_FAILED })
      [ result, nil ]
    end

    def write_from_brief(project)
      Ai::TextGenerator.new.call(system_prompt: system_prompt_for(project), user_prompt: user_prompt_for(project))
    end

    def write_from_research(project, research)
      writer = Ai::ResearchGenerator.new(model: script_model)
      results = [ writer.call(instructions: system_prompt_for(project) + RESEARCH_RULES, input: research_prompt_for(project, research),
                              effort: "low") ]
      text = results.first.text
      opening = opening_size(project, paragraphs_of(text))
      if text.split.size > longest(project)
        results << writer.call(instructions: format(CUT_PROMPT, opening: opening), effort: "low", input: cut_input(project, text))
        text = cut_paragraphs(text, results.last.text, project.target_word_count, opening)
      end
      if hook?(project) && weak_opening?(project, text, opening)
        results << writer.call(instructions: format(OPENING_PROMPT, first: first_words(project)), effort: "low",
                               input: opening_input(project, text, opening))
        text = with_opening(project, text, results.last.text, opening)
      end
      text, @check = checked(project, text, research, opening)
      Ai::TextGenerator::Result.new(text: text, provider: results.first.provider, model: results.first.model,
                                    total_tokens: results.sum(&:total_tokens), cost_usd: results.sum(&:cost_usd))
    rescue Ai::OutOfCredits
      raise
    rescue Ai::Error => e
      Rails.logger.warn("Script from research failed for project #{project.id}: #{e.message}; writing from the brief")
      project.merge_settings!({ "check_error" => CHECK_FAILED })
      nil
    end

    # A long video may run 10% over its target before it's cut. A Short's word count is its most, as it
    # must stay under YouTube's 3 minutes.
    def longest(project)
      project.short? ? project.target_word_count : project.target_word_count * MAX_LENGTH_RATIO
    end

    def length_line(project)
      return "Length: a YouTube Short, as long as the idea needs, at most #{Project::SHORT_MAX_SECONDS} seconds (#{project.target_word_count} words)" if project.short?

      "Target length: #{project.target_length_minutes} minutes (about #{project.target_word_count} words)"
    end

    def system_prompt_for(project)
      type = project.video_type
      prompt = format(SYSTEM_PROMPT, type: type.name.downcase, structure: type.structure_for(project.target_length_minutes), ending: type.ending)
      return prompt + SHORT_RULES if project.short?

      return prompt unless hook?(project)

      prompt + format(OPENING_RULES, seconds: OPENING_SECONDS, words: opening_words(project), first: first_words(project))
    end

    # A long video whose type opens on a hook: every type but the sleep story. A Short has its own rules.
    def hook?(project)
      !project.short? && project.video_type.hook?
    end

    def opening_words(project)
      OPENING_SECONDS * project.words_per_minute / 60
    end

    # The most words scene 1 holds, so it isn't cut mid-sentence to fit the opening clip (StoryboardScenes).
    def first_words(project)
      (project.first_scene_max_ms * project.words_per_minute / 60_000.0).floor
    end

    # How many paragraphs the opening takes: those read in the first OPENING_SECONDS, at least two and
    # never the last. A Short's opening is its first two.
    def opening_size(project, paragraphs)
      return 2 if project.short?

      words = 0
      size = paragraphs.take_while { |paragraph| (words < opening_words(project)).tap { words += paragraph.split.size } }.size
      size.clamp(2, [ paragraphs.size - 1, 2 ].max)
    end

    # Whether the opening fails: its first sentence is a question or a stock opener, its first
    # paragraph is too long for scene 1, or it names its own parts.
    def weak_opening?(project, text, opening)
      paragraphs = paragraphs_of(text)
      first = text.to_s.strip[/\A.*?[.!?]["”’)]*(?=\s|\z)/m] || text.to_s.strip
      first.match?(/\?["”’)]*\z/) || first.match?(WEAK_OPENING) || paragraphs.first.to_s.split.size > first_words(project) ||
        paragraphs.first(opening).join(" ").match?(NAMED_OPENING)
    end

    def opening_input(project, text, opening)
      paragraphs = paragraphs_of(text)
      "Brief: #{project.prompt}\n\nOpening to rewrite:\n\n#{paragraphs.first(opening).join("\n\n")}\n\n" \
        "The rest of the script:\n\n#{paragraphs.drop(opening).join("\n\n")}"
    end

    # The script with its rewritten opening, or as it was when the rewrite is empty or still weak.
    def with_opening(project, text, reply, opening)
      rewritten = paragraphs_of(reply.to_s.gsub(/^```\w*$/, ""))
      if rewritten.empty? || weak_opening?(project, rewritten.join("\n\n"), rewritten.size)
        Rails.logger.warn("The rewritten opening for project #{project.id} is still weak; keeping the first one")
        return text
      end

      (rewritten + paragraphs_of(text).drop(opening)).join("\n\n")
    end

    # The script after Ai::ScriptCheck, and the check (nil when it couldn't run: the script is kept as
    # written). What it fixed is kept on the project (settings["script_check"]) for review. A fix that
    # would weaken a good opening (a question, a stock opener) is undone; the others stay.
    def checked(project, text, research, opening)
      check = Ai::ScriptCheck.new.call(script: text, research: research)
      before = paragraphs_of(text)
      after = paragraphs_of(check.text)
      if hook?(project) && !weak_opening?(project, text, opening)
        (0...opening).each do |index|
          after[index] = before[index] if after[index] != before[index] && weak_opening?(project, after.join("\n\n"), opening)
        end
      end
      kept = check.fixes.select { |fix| after[fix["paragraph"] - 1] == fix["after"] }
      project.merge_settings!({ "script_check" => kept })
      [ after.join("\n\n"), check ]
    rescue Ai::OutOfCredits
      raise
    rescue Ai::Error => e
      Rails.logger.warn("Script check failed for project #{project.id}: #{e.message}; keeping the script as written")
      project.merge_settings!({ "check_error" => CHECK_FAILED })
      [ text, nil ]
    end

    def paragraphs_of(text)
      text.split(/\n\s*\n/).map(&:strip).reject(&:empty?)
    end

    # The draft with numbered paragraphs, and how many to list: enough to remove the extra words,
    # plus a few spare.
    def cut_input(project, draft)
      paragraphs = paragraphs_of(draft)
      extra = draft.split.size - project.target_word_count
      needed = (extra / (draft.split.size / paragraphs.size.to_f)).ceil + 3
      numbered = paragraphs.each_with_index.map { |paragraph, index| "[#{index + 1}] #{paragraph}" }
      "Target: about #{project.target_word_count} words. This draft has #{draft.split.size} words in #{paragraphs.size} " \
        "paragraphs, about #{extra} too many: list at least #{needed} paragraphs.\n\n#{numbered.join("\n\n")}"
    end

    # Removes the listed paragraphs, in the order given, until the script is at its target length.
    # The opening (its first `opening` paragraphs) and the ending are always kept. A reply that isn't
    # the JSON asked for leaves the draft as it is.
    def cut_paragraphs(draft, reply, target, opening)
      paragraphs = paragraphs_of(draft)
      kept = [ *0...opening, paragraphs.size - 1 ]
      numbers = Array(JSON.parse(reply[/\{.*\}/m].to_s)["cut"]).map(&:to_i).map(&:pred).uniq
      cut = []
      numbers.each do |index|
        break if (paragraphs.values_at(*(paragraphs.each_index.to_a - cut))).join(" ").split.size <= target
        cut << index if index.between?(0, paragraphs.size - 1) && !kept.include?(index)
      end
      paragraphs.reject.with_index { |_, index| cut.include?(index) }.join("\n\n")
    rescue JSON::ParserError, TypeError, NoMethodError
      Rails.logger.warn("Couldn't read the paragraphs to cut; keeping the long script")
      draft
    end

    def script_model
      ENV["OPENAI_SCRIPT_MODEL"].presence || ENV.fetch("OPENAI_DIRECTOR_MODEL", Ai::ResearchGenerator::DEFAULT_MODEL)
    end

    # New research, saved on the project. nil when the Director is off or research failed.
    def research_for(project)
      return unless Ai::Director.enabled?

      key = Ai::Researcher.key_for(project)
      research = Ai::Researcher.new.call(project)
      project.api_usages.create!(provider: Ai::ResearchGenerator::PROVIDER, operation: "research",
                                 units: research.total_tokens, cost_usd: research.cost_usd)
      if research.niche_cost_usd.positive?
        project.api_usages.create!(provider: Ai::ResearchGenerator::PROVIDER, operation: "research_niche", units: 1,
                                   cost_usd: research.niche_cost_usd)
      end
      if research.check_cost_usd.positive?
        project.api_usages.create!(provider: Ai::ResearchGenerator::PROVIDER, operation: "fact_check",
                                   units: research.check_tokens, cost_usd: research.check_cost_usd)
      end
      if research.dropped_articles.any?
        Rails.logger.info("Research named articles that don't exist for project #{project.id}: #{research.dropped_articles.inspect}")
      end
      project.merge_settings!({ "research" => research.to_settings(key) }, remove: [ "research_error" ])
      project.settings["research"]
    rescue Ai::OutOfCredits
      raise
    rescue Ai::Error => e
      Rails.logger.warn("Research failed for project #{project.id}: #{e.message}; writing the script from the brief")
      project.merge_settings!({ "research_error" => RESEARCH_FAILED })
      nil
    end

    def user_prompt_for(project)
      lines = [ "Video type: #{project.video_type.name}", "Brief: #{project.prompt}", "Tone: #{project.tone}",
                length_line(project) ]
      lines << "The creator's instructions: #{project.instructions}" if project.instructions.present?
      lines.join("\n")
    end

    def research_prompt_for(project, research)
      subjects = Array(research["visual_subjects"]).map do |subject|
        "- #{subject["name"]} (#{[ subject["kind"], subject["year"] ].compact.join(", ")})"
      end
      words = project.target_word_count
      count = if project.short?
        "Word count: at most #{words} words, as few as the idea needs, in paragraphs of 10 to 18 words."
      else
        "Word count: between #{(words * 0.9).round} and #{(words * 1.1).round} words, in about #{(words / WORDS_PER_PARAGRAPH.to_f).round} paragraphs."
      end
      lines = [ user_prompt_for(project), count ]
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

      listed = pictures.map do |picture|
        "- #{picture["shows"]}#{" (#{picture["year"]})" if picture["year"].present?}#{" (footage)" if picture["media_type"] == "video"}"
      end
      "\nPictures the video has (tell the story so most paragraphs can show one of these, and open on the most " \
        "striking moments among them; a moment with no picture is shown with an illustration, so don't leave out key " \
        "moments for lack of one):\n#{listed.join("\n")}"
    end
end
