require "test_helper"

class ScriptWriterTest < ActiveSupport::TestCase
  # Stands in for Ai::TextGenerator so no test calls the real provider.
  FakeGenerator = Struct.new(:result, :error) do
    attr_reader :received

    def call(system_prompt:, user_prompt:, **)
      @received = { system_prompt: system_prompt, user_prompt: user_prompt }
      raise error if error

      result
    end
  end

  setup do
    @project = users(:one).projects.create!(
      prompt: "The hidden engineering of suspension bridges",
      tone: "dramatic",
      target_length_minutes: 4
    )
  end

  def generation_result(text: "A gripping hook.\n\nThe turning point.", total_tokens: 1_200, cost_usd: BigDecimal("0.00032"))
    Ai::TextGenerator::Result.new(
      text: text, provider: "openai", model: "gpt-4o-mini", total_tokens: total_tokens, cost_usd: cost_usd
    )
  end

  # Stands in for Ai::ScriptCheck: applies the fixes given ({ paragraph number => new text }), or
  # raises. Records what it was asked.
  class FakeCheck
    attr_reader :calls

    def initialize(fixes: {}, error: nil)
      @fixes = fixes
      @error = error
      @calls = []
    end

    def call(script:, research:)
      @calls << { script: script, research: research }
      raise @error if @error

      paragraphs = script.split(/\n\s*\n/)
      fixes = @fixes.map do |number, after|
        { "paragraph" => number, "kind" => "not_in_research", "issue" => "x", "before" => paragraphs[number - 1], "after" => after }
      end
      fixes.each { |fix| paragraphs[fix["paragraph"] - 1] = fix["after"] }
      Ai::ScriptCheck::Result.new(text: paragraphs.join("\n\n"), fixes: fixes, total_tokens: 2_000, cost_usd: BigDecimal("0.004"))
    end
  end

  # Without a researcher the Director is off, so the script is written from the brief alone.
  def perform_with(generator, researcher: nil, writer: nil, check: FakeCheck.new)
    with_stubbed_method(Ai::Director, :enabled?, -> { !researcher.nil? }) do
      with_stubbed_new(Ai::Researcher, researcher) do
        with_stubbed_new(Ai::ResearchGenerator, writer) do
          with_stubbed_new(Ai::TextGenerator, generator) do
            with_stubbed_new(Ai::ScriptCheck, check) do
              ScriptWriter.new.write(@project)
            end
          end
        end
      end
    end
  end

  # Stands in for the research step: canned research, or an error. Counts its calls.
  class FakeResearcher
    attr_reader :calls

    def initialize(error: nil, story_check: { "status" => "verified", "note" => "" }, check_cost_usd: 0)
      @error = error
      @story_check = story_check
      @check_cost_usd = check_cost_usd
      @calls = 0
    end

    def call(_project)
      @calls += 1
      raise @error if @error

      Ai::Researcher::Research.new(
        facts: [ "Suspension cables are spun from thousands of steel wires." ], articles: [ "Suspension bridge" ],
        visual_subjects: [ { "name" => "Golden Gate Bridge", "kind" => "building", "article" => "Golden Gate Bridge", "year" => "1937" } ],
        uncertain: [ "Legend says a worker is sealed in a tower." ], story_check: @story_check, total_tokens: 20_000, cost_usd: BigDecimal("0.2"),
        searches: 4, dropped_articles: [], check_tokens: 9_000, check_cost_usd: @check_cost_usd)
    end
  end

  # Stands in for the strong model that writes the script from the research.
  # texts: what each call returns, in order (the last one repeats).
  class FakeWriter
    attr_reader :args, :calls

    def initialize(text: "The Golden Gate Bridge opened in 1937.", texts: nil, error: nil)
      @texts = texts || [ text ]
      @error = error
      @calls = []
    end

    def call(**args)
      @args = args
      @calls << args
      raise @error if @error

      Ai::ResearchGenerator::Result.new(text: @texts[[ @calls.size - 1, @texts.size - 1 ].min], provider: "openai",
                                        model: "gpt-5.5", total_tokens: 3_000, cost_usd: BigDecimal("0.05"), searches: 0)
    end
  end

  test "saves the script as version 1" do
    perform_with(FakeGenerator.new(generation_result))

    script = @project.reload.latest_script
    assert_equal 1, script.version
    assert_equal "A gripping hook.\n\nThe turning point.", script.body
  end

  test "records token usage and estimated cost against the project" do
    perform_with(FakeGenerator.new(generation_result(total_tokens: 1_200, cost_usd: BigDecimal("0.00032"))))

    usage = @project.api_usages.sole
    assert_equal "openai", usage.provider
    assert_equal "script", usage.operation
    assert_equal 1_200, usage.units
    assert_equal BigDecimal("0.00032"), usage.cost_usd
  end

  test "asks for a narration prompt that carries the brief, tone and target length" do
    generator = FakeGenerator.new(generation_result)
    perform_with(generator)

    assert_includes generator.received[:system_prompt], "first 15 seconds"
    assert_includes generator.received[:system_prompt], "Plain narration text only"
    assert_includes generator.received[:system_prompt].squish, "Each paragraph is one shot of the video"
    # Project 52 narrated "A stacked bar showing ... makes the idea simple" and "Now look at a monthly
    # budget spreadsheet", and said "the upgraded 4-bedroom suburban house" six times.
    assert_includes generator.received[:system_prompt].squish, "Never a chart, graph, spreadsheet, table, icon, diagram or screen"
    assert_includes generator.received[:system_prompt].squish, "never direct the picture: no \"Now look at\""
    assert_includes generator.received[:system_prompt].squish, "never repeat a long name word for word"
    assert_includes generator.received[:user_prompt], "The hidden engineering of suspension bridges"
    assert_includes generator.received[:user_prompt], "Tone: dramatic"
    assert_includes generator.received[:user_prompt], "4 minutes (about 620 words)"
  end

  test "the video type sets the script's structure and ending" do
    @project.update!(video_type: "countdown", target_length_minutes: 6)
    generator = FakeGenerator.new(generation_result)
    perform_with(generator)

    prompt = generator.received[:system_prompt]
    assert_includes prompt, "of one kind: countdown"
    assert_includes prompt, "7 items, counted down from number 7 to number one"
    assert_includes prompt, "End on number one's strongest fact."
    assert_not_includes prompt, "turning point about halfway"
    assert_includes generator.received[:user_prompt], "Video type: Countdown"
  end

  test "a Short asks for a hook at once, one idea, a punchline, and lets the script decide its length, up to 3 minutes" do
    @project.update!(target_length_minutes: "short", video_type: "countdown")
    generator = FakeGenerator.new(generation_result)
    perform_with(generator)

    assert_includes generator.received[:system_prompt], "This is a YouTube Short"
    assert_includes generator.received[:system_prompt].squish, "as long as the idea needs and not a sentence longer"
    assert_includes generator.received[:system_prompt], "Paragraphs of 10 to 18 words"
    words = @project.target_word_count
    assert_includes generator.received[:user_prompt],
                    "Length: a YouTube Short, as long as the idea needs, at most #{Project::SHORT_MAX_SECONDS} seconds (#{words} words)"
  end

  test "a Short is cut back only past its most words, never 10% over, to stay under 3 minutes" do
    @project.update!(target_length_minutes: "short")
    most = @project.target_word_count
    paragraphs = Array.new((most / 12.0).ceil + 2) { |number| "Paragraph #{number} " + ("word " * 10).strip }
    writer = FakeWriter.new(texts: [ paragraphs.join("\n\n"), '{"cut": [3, 4, 5, 6, 7, 8]}' ])

    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new, writer: writer)

    assert_equal 2, writer.calls.size
    assert_includes writer.calls.first[:input], "Word count: at most #{most} words"
    assert_operator @project.reload.latest_script.body.split.size, :<=, most
  end

  test "a project from before types writes a documentary" do
    generator = FakeGenerator.new(generation_result)
    perform_with(generator)

    assert_includes generator.received[:system_prompt], "turning point about halfway"
    assert_includes generator.received[:system_prompt], "End on a concrete fact, place or image rather than a moral."
  end

  test "a rewrite saves a new version and keeps the previous one" do
    @project.scripts.create!(body: "Original draft", version: 1)
    @project.update!(status: :script_ready)

    perform_with(FakeGenerator.new(generation_result(text: "Rewritten draft")))

    assert_equal [ "Original draft", "Rewritten draft" ], @project.reload.scripts.map(&:body)
    assert_equal [ 1, 2 ], @project.scripts.map(&:version)
  end

  test "when the provider fails, nothing is saved and the error is raised" do
    assert_raises(Ai::Error) { perform_with(FakeGenerator.new(nil, Ai::TextGenerator::Error.new("timeout"))) }

    assert_nil @project.reload.latest_script
    assert_equal 0, @project.api_usages.count
  end

  test "researches first, then writes the script from the facts with the strong model" do
    @project.update!(instructions: "Focus on the cables.")
    writer = FakeWriter.new
    fallback = FakeGenerator.new(generation_result)

    perform_with(fallback, researcher: FakeResearcher.new, writer: writer)

    @project.reload
    assert_equal "The Golden Gate Bridge opened in 1937.", @project.latest_script.body
    assert_nil fallback.received
    prompt = writer.args[:input]
    assert_includes prompt, "- Suspension cables are spun from thousands of steel wires."
    assert_includes prompt, "- Golden Gate Bridge (building, 1937)"
    assert_includes prompt, "- Legend says a worker is sealed in a tower."
    assert_includes prompt, "The creator's instructions: Focus on the cables."
    assert_includes writer.args[:instructions], "Every paragraph names at least one concrete visual subject"
    assert_includes writer.args[:instructions], "Never name Wikipedia"
    assert_nil writer.args[:domains]
    assert_equal [ "Suspension cables are spun from thousands of steel wires." ], @project.settings["research"]["facts"]
    assert_equal({ "research" => BigDecimal("0.2"), "script" => BigDecimal("0.05"), "script_check" => BigDecimal("0.004") },
                 @project.api_usages.pluck(:operation, :cost_usd).to_h)
  end

  test "records the fact check apart from the research, and keeps looks out of the narration" do
    writer = FakeWriter.new
    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new(check_cost_usd: BigDecimal("0.004")), writer: writer)

    assert_equal({ "research" => BigDecimal("0.2"), "fact_check" => BigDecimal("0.004"), "script" => BigDecimal("0.05"),
                   "script_check" => BigDecimal("0.004") },
                 @project.api_usages.pluck(:operation, :cost_usd).to_h)
    assert_includes writer.args[:instructions].squish, "Instructions about how pictures, colours, lighting or the opening clip look"
    assert_includes writer.args[:instructions], "Every date, age and number you write must be one the research facts give."
  end

  test "tells the writer when the brief's own story couldn't be verified" do
    writer = FakeWriter.new
    check = { "status" => "unverified", "note" => "No reliable source reports the sealed worker." }

    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new(story_check: check), writer: writer)

    assert_includes writer.args[:input], "The brief's story: unverified. No reliable source reports the sealed worker."
    assert_includes writer.args[:instructions], "framed as what is told"
  end

  # A sleep story has no hook, so its opening is never rewritten and the cut tests count only the cut.
  test "asks for the target length, and cuts the paragraphs the model picks from a script that is much too long" do
    @project.update!(video_type: "sleep")
    paragraphs = (1..30).map { |number| "Paragraph #{number} " + ("word " * 23).strip }
    writer = FakeWriter.new(texts: [ paragraphs.join("\n\n"), 'Cut these: {"cut": [1, 30, 99, 5, 6, 7, 8, 9, 10, 11, 12]}' ])

    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new, writer: writer)

    assert_includes writer.calls.first[:input], "Word count: between 558 and 682 words, in about 25 paragraphs."
    assert_equal 2, writer.calls.size
    assert_includes writer.calls.second[:instructions], "Never list paragraphs 1 to 4 (the opening)"
    assert_includes writer.calls.second[:input], "This draft has 750 words in 30 paragraphs, about 130 too many: list at least 9 paragraphs."
    assert_includes writer.calls.second[:input], "[30] Paragraph 30"
    body = @project.reload.latest_script.body
    kept = body.split("\n\n").map { |paragraph| paragraph[/Paragraph (\d+)/, 1].to_i }
    assert_equal [ 1, 2, 3, 4, *11..30 ], kept, "the hook and ending stay; 5 to 10 go, then it stops at the target"
    assert_equal 600, body.split.size
    assert_equal BigDecimal("0.1"), @project.api_usages.find_by(operation: "script").cost_usd
  end

  test "a cut reply that isn't JSON keeps the long script" do
    @project.update!(video_type: "sleep")
    long = (1..30).map { |number| "Paragraph #{number} " + ("word " * 23).strip }.join("\n\n")
    writer = FakeWriter.new(texts: [ long, "Sorry, I can't." ])

    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new, writer: writer)

    assert_equal long, @project.reload.latest_script.body
  end

  test "lists the media catalog's usable pictures for the writer, and asks for each moment once" do
    writer = FakeWriter.new
    @project.update!(settings: { "catalog" => [ { "id" => "m1", "shows" => "Ronaldo lifting the Euro trophy", "year" => "2016", "usable" => true },
                                                { "id" => "m2", "shows" => "A shopping mall", "usable" => false } ] })

    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new, writer: writer)

    assert_includes writer.args[:input], "Pictures the video has"
    assert_includes writer.args[:input], "- Ronaldo lifting the Euro trophy (2016)"
    assert_not_includes writer.args[:input], "shopping mall"
    assert_includes writer.args[:instructions], "Tell each moment once"
  end

  test "a script within the length is not shortened" do
    writer = FakeWriter.new(text: "The Golden Gate Bridge opened in 1937.\n\n#{"word " * 648}")

    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new, writer: writer)

    assert_equal 1, writer.calls.size
  end

  test "a rewrite with the same brief reuses the stored research" do
    researcher = FakeResearcher.new
    perform_with(FakeGenerator.new(generation_result), researcher: researcher, writer: FakeWriter.new)

    perform_with(FakeGenerator.new(generation_result), researcher: researcher, writer: FakeWriter.new(text: "Second draft."))

    assert_equal 1, researcher.calls
    assert_equal "Second draft.", @project.reload.latest_script.body
    assert_equal 1, @project.api_usages.where(operation: "research").count
  end

  test "a changed brief researches again" do
    researcher = FakeResearcher.new
    perform_with(FakeGenerator.new(generation_result), researcher: researcher, writer: FakeWriter.new)
    @project.reload.update!(instructions: "Focus on the towers instead.")

    perform_with(FakeGenerator.new(generation_result), researcher: researcher, writer: FakeWriter.new)

    assert_equal 2, researcher.calls
  end

  test "when research fails, the script is written from the brief as before" do
    fallback = FakeGenerator.new(generation_result(text: "From the brief."))

    perform_with(fallback, researcher: FakeResearcher.new(error: Ai::Error.new("Research call failed: timeout")), writer: FakeWriter.new)

    @project.reload
    assert_equal "From the brief.", @project.latest_script.body
    assert_includes fallback.received[:user_prompt], "The hidden engineering of suspension bridges"
    assert_nil @project.settings["research"]
    assert_equal [ "script" ], @project.api_usages.pluck(:operation)
  end

  test "when the strong model fails, the cheap model writes from the brief and the research is kept" do
    fallback = FakeGenerator.new(generation_result(text: "From the brief."))

    perform_with(fallback, researcher: FakeResearcher.new, writer: FakeWriter.new(error: Ai::Error.new("Research call failed: 500")))

    @project.reload
    assert_equal "From the brief.", @project.latest_script.body
    assert @project.settings["research"].present?
  end

  test "a long video opens on a hook said at once, in short paragraphs; a sleep story and a Short have their own openings" do
    generator = FakeGenerator.new(generation_result)
    perform_with(generator)

    prompt = generator.received[:system_prompt].squish
    assert_includes prompt, "The opening (the first 30 seconds, about 77 words) decides whether viewers stay"
    assert_includes prompt, "Never open with a question, a definition, background"
    assert_includes prompt, "Opening paragraphs are 8 to 15 words each"
    assert_includes prompt, "one sentence of at most 11 words (it plays over a 5-second opening clip)"
    assert_includes prompt, "no \"this video\", \"the open question is\""
    assert_not_includes prompt, "a sharp question"

    @project.update!(video_type: "sleep")
    perform_with(generator)
    assert_not_includes generator.received[:system_prompt], "The opening (the first"

    @project.update!(video_type: "documentary", target_length_minutes: "short")
    perform_with(generator)
    assert_not_includes generator.received[:system_prompt], "The opening (the first"
  end

  # The hook, then paragraphs of 20 words: the first five make the opening (77 words at this project's pace).
  def draft(first)
    ([ first ] + (2..8).map { |number| "Paragraph #{(%w[word] * 18).join(" ")} #{number}." }).join("\n\n")
  end

  test "the script is checked against the research: its fixes are saved, listed on the project and costed apart" do
    check = FakeCheck.new(fixes: { 3 => "Paragraph 3, as the research tells it." })
    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new,
                                                       writer: FakeWriter.new(text: draft("The Tacoma Narrows Bridge fell in 1940.")), check: check)

    assert_equal [ "Suspension cables are spun from thousands of steel wires." ], check.calls.sole[:research]["facts"]
    assert_equal "Paragraph 3, as the research tells it.", @project.reload.latest_script.body.split("\n\n").third
    assert_equal [ 3 ], @project.settings["script_check"].pluck("paragraph")
    assert_equal BigDecimal("0.004"), @project.api_usages.find_by!(operation: "script_check").cost_usd
  end

  test "a fix that would open on a question keeps the opening; a check that fails keeps the script; no research, no check" do
    good = draft("The Tacoma Narrows Bridge fell in 1940.")
    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new, writer: FakeWriter.new(text: good),
                 check: FakeCheck.new(fixes: { 1 => "Did the bridge really fall?", 2 => "Paragraph 2, fixed." }))
    paragraphs = @project.reload.latest_script.body.split("\n\n")
    assert_equal [ "The Tacoma Narrows Bridge fell in 1940.", "Paragraph 2, fixed." ], paragraphs.first(2)
    assert_equal [ 2 ], @project.settings["script_check"].pluck("paragraph"), "the undone fix isn't listed"

    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new, writer: FakeWriter.new(text: good),
                 check: FakeCheck.new(error: Ai::Error.new("down")))
    assert_equal good, @project.reload.latest_script.body

    brief = FakeCheck.new
    perform_with(FakeGenerator.new(generation_result), check: brief)
    assert_empty brief.calls
  end

  test "an opening on a question is rewritten once, and the rest of the script is kept" do
    rewritten = "The Tacoma Narrows Bridge tore itself apart in 1940.\n\nWind alone did it, and engineers learned why."
    writer = FakeWriter.new(texts: [ draft("Why did the bridge fall?"), "```\n#{rewritten}\n```" ])

    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new, writer: writer)

    assert_equal 2, writer.calls.size
    assert_includes writer.calls.second[:instructions], "You rewrite the opening of a narration script"
    assert_includes writer.calls.second[:input], "Opening to rewrite:\n\nWhy did the bridge fall?"
    assert_includes writer.calls.second[:input], "The rest of the script:\n\nParagraph"
    paragraphs = @project.reload.latest_script.body.split("\n\n")
    assert_equal rewritten.split("\n\n"), paragraphs.first(2)
    assert_equal (6..8).map { |number| "#{number}." }, paragraphs.drop(2).map { |paragraph| paragraph.split.last }
    assert_equal BigDecimal("0.1"), @project.api_usages.find_by(operation: "script").cost_usd
  end

  test "a stock opener is rewritten too, a rewrite that is still weak keeps the draft, and a hook needs no rewrite" do
    weak = draft("Imagine a bridge that dances.")
    writer = FakeWriter.new(texts: [ weak, "Did you know it fell?" ])
    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new, writer: writer)
    assert_equal 2, writer.calls.size
    assert_equal weak, @project.reload.latest_script.body

    writer = FakeWriter.new(texts: [ draft("In 1940 the bridge tore itself apart.") ])
    perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new, writer: writer)
    assert_equal 1, writer.calls.size
  end

  test "a first paragraph too long for scene 1, or an opening that names its parts, is rewritten" do
    rewritten = "The Tacoma Narrows Bridge tore itself apart in 1940.\n\nWind alone did it."
    [ draft("In 1940 the Tacoma Narrows Bridge in Washington tore itself apart in a steady wind."),
      draft("In 1940 the bridge tore itself apart.").sub("Paragraph", "This video shows") ].each do |weak|
      writer = FakeWriter.new(texts: [ weak, rewritten ])
      perform_with(FakeGenerator.new(generation_result), researcher: FakeResearcher.new, writer: writer)

      assert_equal 2, writer.calls.size
      assert_includes writer.calls.second[:instructions], "one sentence of at most 11 words"
      assert @project.reload.latest_script.body.start_with?(rewritten)
    end
  end

  test "an empty script is not saved" do
    assert_raises(ActiveRecord::RecordInvalid) { perform_with(FakeGenerator.new(generation_result(text: ""))) }

    assert_equal 0, @project.reload.api_usages.count
  end
end
