require "test_helper"

class Ai::ResearcherTest < ActiveSupport::TestCase
  class FakeGenerator
    attr_reader :args

    def initialize(text)
      @text = text
    end

    def call(**args)
      @args = args
      Ai::ResearchGenerator::Result.new(text: @text, provider: "openai", model: "gpt-5.5", total_tokens: 25_000,
                                        cost_usd: BigDecimal("0.24"), searches: 5)
    end
  end

  class FakeTitles
    def initialize(real, error: nil)
      @real = real
      @error = error
    end

    def resolve(titles)
      raise @error if @error

      titles.uniq.to_h { |title| [ title, @real.fetch(title, nil) ] }
    end
  end

  class FakeTexts
    attr_reader :titles

    def initialize(texts)
      @texts = texts
    end

    def fetch(titles)
      @titles = titles
      @texts.slice(*titles)
    end
  end

  # Returns the verdicts given, or raises.
  # Picks the niche it's given (general unless said), at the picker's real cost.
  class FakePicker
    attr_reader :args

    def initialize(key = "general")
      @key = key
    end

    def call(**args)
      @args = args
      Ai::NichePicker::Result.new(niche: ResearchNiche.find(@key), provider: "openai", model: "gpt-4o-mini", cost_usd: BigDecimal("0.0001"))
    end
  end

  class FakeChecker
    attr_reader :args

    def initialize(verdicts = [], error: nil)
      @verdicts = verdicts
      @error = error
    end

    def call(**args)
      @args = args
      raise @error if @error

      Ai::FactChecker::Check.new(verdicts: @verdicts, total_tokens: 9_000, cost_usd: BigDecimal("0.004"))
    end
  end

  setup do
    @project = users(:one).projects.create!(prompt: "Prince Philip: the baby smuggled out of Greece in an orange box",
                                            tone: "dramatic", target_length_minutes: 5,
                                            instructions: "Focus on the escape.")
  end

  def answer
    "```json\n" + {
      facts: [ "Philip was born at Mon Repos, Corfu, on 10 June 1921.", "", "HMS Calypso evacuated the family in December 1922." ],
      articles: [ "Prince Philip", "HMS Calypso (D61)", "Invented Escape Article" ],
      visual_subjects: [
        { name: "HMS Calypso", kind: "ship", article: "HMS Calypso (D61)", year: "1922" },
        { name: "Orange crate cot", kind: "furniture", article: "Made Up Crate", year: nil },
        { name: "hms calypso", kind: "ship" },
        { name: "Monthly budget spreadsheet (showing mortgage lines)", kind: "document" },
        { name: "Stacked bar showing raise split into spent vs saved", kind: "object" },
        "not a hash"
      ],
      uncertain: [ "That he was hidden as cargo is a later embellishment." ],
      story_check: { status: "attributed", note: "  Biographers report the fruit-box cot. " }
    }.to_json + "\n```"
  end

  def research(titles: FakeTitles.new({ "Prince Philip" => "Prince Philip, Duke of Edinburgh", "HMS Calypso (D61)" => "HMS Calypso (D61)" }))
    generator = FakeGenerator.new(answer)
    [ Ai::Researcher.new(picker: FakePicker.new, generator: generator, titles: titles, texts: FakeTexts.new({})).call(@project), generator ]
  end

  test "searches Wikipedia first, then news and reference sites, with the brief and instructions" do
    _research, generator = research

    assert_equal "en.wikipedia.org", generator.args[:domains].first
    assert_equal ResearchNiche.general.search_domains, generator.args[:domains]
    assert_includes generator.args[:input], "Niche: General. Search only these sites: en.wikipedia.org, britannica.com"
    # Project 55 cited only Wikipedia, and its subjects ("a modest used economy sedan") were repeated word for word.
    assert_includes generator.args[:instructions].squish, "Use the niche's own sites, not only Wikipedia"
    assert_includes generator.args[:instructions], "named in 2 to 5 words"
    assert_equal Ai::Researcher::MAX_SEARCHES, generator.args[:max_searches]
    assert_equal "medium", generator.args[:effort], "a 5-minute video researches at medium effort"
    assert_includes generator.args[:input], "Brief: Prince Philip: the baby smuggled"
    assert_includes generator.args[:input], "Video type: Documentary. Research the story the brief asks for"
    assert_includes generator.args[:input], "The creator's instructions: Focus on the escape."
  end

  test "researches with the small model unless OPENAI_RESEARCH_MODEL says otherwise" do
    previous = ENV["OPENAI_RESEARCH_MODEL"]
    ENV.delete("OPENAI_RESEARCH_MODEL")
    assert_equal "gpt-6.1-terra", Ai::Researcher.model
    ENV["OPENAI_RESEARCH_MODEL"] = "gpt-5.5"
    assert_equal "gpt-5.5", Ai::Researcher.model
  ensure
    ENV["OPENAI_RESEARCH_MODEL"] = previous
  end

  test "searches only the picked niche's sites (at most 10), and says where the facts came from" do
    picker = FakePicker.new("finance")
    generator = FakeGenerator.new(sourced_answer)
    result = Ai::Researcher.new(picker: picker, generator: generator, titles: FakeTitles.new({}), texts: FakeTexts.new({})).call(@project)

    assert_equal "Prince Philip: the baby smuggled out of Greece in an orange box. Focus on the escape.", picker.args[:brief]
    assert_equal ResearchNiche.find("finance").search_domains, generator.args[:domains]
    assert_operator generator.args[:domains].size, :<=, ResearchNiche::MAX_DOMAINS
    assert_includes generator.args[:domains], "sec.gov"
    assert_not_includes generator.args[:domains], "espn.com"
    assert_equal "finance", result.niche
    # Guardian, history.com and a made-up site aren't finance search sites.
    assert_equal({ "en.wikipedia.org" => 4, "outside" => 4, "bbc.com" => 1 }, result.sources)
    assert_equal BigDecimal("0.0001"), result.niche_cost_usd
    assert_equal "finance", result.to_settings("k")["niche"]
  end

  test "a 3-minute video asks for 15 facts at medium effort; a Short for 8 at low" do
    _result, generator = research
    assert_includes generator.args[:input], "Facts: at least 15, up to 20"
    assert_equal "medium", generator.args[:effort]

    @project.target_length_minutes = 1
    _result, generator = research
    assert_includes generator.args[:input], "Facts: at least 8, up to 20"
    assert_equal "low", generator.args[:effort]
  end

  test "source notes leave the facts, and a fact the research itself doubts moves to the doubtful ones (neck-pain test)" do
    answer = { facts: [
                 { fact: "Forward head posture is linked to neck pain. (Wikipedia: Forward head posture).", sources: [] },
                 { fact: "Symptoms include muscle tightness (Mayo Clinic; NHS).", sources: [] },
                 { fact: "Each inch adds about 10 pounds of extra load on the neck.", sources: [] },
                 { fact: "About 10% of episodes become chronic.", sources: [] }
               ],
               uncertain: [ "The popular 10 pounds per inch rule is repeated widely but rests on one model." ],
               visual_subjects: [ { name: "NHS patient information leaflet", kind: "document" }, { name: "A physiotherapist", kind: "person" } ] }.to_json
    result = Ai::Researcher.new(picker: FakePicker.new("health"), generator: FakeGenerator.new(answer), titles: FakeTitles.new({}),
                                texts: FakeTexts.new({})).call(@project)

    assert_equal [ "Forward head posture is linked to neck pain.", "Symptoms include muscle tightness.",
                   "About 10% of episodes become chronic." ], result.facts
    assert_includes result.uncertain, "Doubted by the research itself: Each inch adds about 10 pounds of extra load on the neck."
    assert_equal [ "A physiotherapist" ], result.visual_subjects.map { |subject| subject["name"] }
  end

  test "keeps facts and subjects (never charts, graphs or spreadsheets: project 52), and only real article titles" do
    result, = research

    assert_equal [ "Philip was born at Mon Repos, Corfu, on 10 June 1921.", "HMS Calypso evacuated the family in December 1922." ],
                 result.facts
    assert_equal [ "Prince Philip, Duke of Edinburgh", "HMS Calypso (D61)" ], result.articles
    assert_equal [ "Invented Escape Article", "Made Up Crate" ], result.dropped_articles
    assert_equal [ { "name" => "HMS Calypso", "kind" => "ship", "article" => "HMS Calypso (D61)", "year" => "1922" },
                   { "name" => "Orange crate cot", "kind" => "object", "article" => nil, "year" => nil } ], result.visual_subjects
    assert_equal [ "That he was hidden as cargo is a later embellishment." ], result.uncertain
    assert_equal BigDecimal("0.24"), result.cost_usd
    assert_equal 5, result.searches
    assert_equal({ "status" => "attributed", "note" => "Biographers report the fruit-box cot." }, result.story_check)
  end

  test "a missing or unknown story check counts as verified" do
    generator = FakeGenerator.new({ facts: [ "A fact." ], story_check: { status: "probably" } }.to_json)
    result = Ai::Researcher.new(picker: FakePicker.new, generator: generator, titles: FakeTitles.new({}), texts: FakeTexts.new({})).call(@project)

    assert_equal({ "status" => "verified", "note" => "" }, result.story_check)
    assert_equal "verified", result.to_settings("key")["story_check"]["status"]
  end

  test "keeps the titles as given when Wikipedia can't be reached" do
    result, = research(titles: FakeTitles.new({}, error: Media::Error.new("en.wikipedia.org responded with 503")))

    assert_equal [ "Prince Philip", "HMS Calypso (D61)", "Invented Escape Article" ], result.articles
    assert_empty result.dropped_articles
  end

  # Project 40's research, with sources: the birth year was wrong, the leave dates right.
  def sourced_answer
    { facts: [
        { fact: "Henry Tandey was born on 30 June 1877.", sources: [ "https://en.wikipedia.org/wiki/Henry_Tandey" ] },
        { fact: "Hitler was on leave from 10 to 28 September 1918.",
          sources: [ "https://en.wikipedia.org/wiki/Henry_Tandey", "https://www.bbc.co.uk/news/a", "https://www.bbc.com/news/b" ] },
        { fact: "Tandey won the Victoria Cross at Marcoing.",
          sources: [ "https://en.wikipedia.org/wiki/Henry_Tandey", "https://www.theguardian.com/a", "https://made-up.example/a" ] },
        { fact: "Tandey died aged 100.", sources: [ "https://en.wikipedia.org/wiki/Henry_Tandey" ] },
        { fact: "Tandey carried a wounded man at Menin in 1914.", sources: [ "https://www.history.com/a" ] }
      ],
      articles: [ "Battle of Cambrai (1918)", "Adolf Hitler" ] }.to_json
  end

  def sourced_research(checker)
    texts = FakeTexts.new({ "Henry Tandey" => "Tandey text", "Battle of Cambrai (1918)" => "Cambrai text", "Adolf Hitler" => "Hitler text" })
    titles = FakeTitles.new({ "Battle of Cambrai (1918)" => "Battle of Cambrai (1918)", "Adolf Hitler" => "Adolf Hitler" })
    result = Ai::Researcher.new(picker: FakePicker.new, generator: FakeGenerator.new(sourced_answer), titles: titles, texts: texts, checker: checker).call(@project)
    [ result, texts ]
  end

  def verdict(verdict, fact, confirmed)
    Ai::FactChecker::Verdict.new(verdict: verdict, fact: fact, confirmed: confirmed)
  end

  test "keeps facts the articles confirm, corrected where the model got them wrong, and demotes or drops the rest" do
    checker = FakeChecker.new([
      verdict("corrected", "Henry Tandey was born on 30 August 1891.", true),
      verdict("not_found", "Hitler was on leave from 10 to 28 September 1918.", false),
      verdict("not_found", "Tandey won the Victoria Cross at Marcoing.", false),
      verdict("corrected", "Tandey died aged 86.", false),
      verdict("not_found", "Tandey carried a wounded man at Menin in 1914.", false)
    ])
    result, texts = sourced_research(checker)

    assert_equal [ "Henry Tandey", "Battle of Cambrai (1918)", "Adolf Hitler" ], texts.titles
    assert_equal 5, checker.args[:facts].size
    # Born: corrected and confirmed by the article. Leave dates: Wikipedia and the BBC (one publisher
    # under two domains) are two sources. Victoria Cross: Wikipedia and the Guardian; the made-up
    # site doesn't count. Died aged 100: the article contradicts it, so it is dropped.
    assert_equal [ "Henry Tandey was born on 30 August 1891.", "Hitler was on leave from 10 to 28 September 1918.",
                   "Tandey won the Victoria Cross at Marcoing." ], result.facts
    assert_equal [ "Not confirmed by two sources: Tandey carried a wounded man at Menin in 1914." ], result.uncertain
    assert_equal({ "checked" => true, "articles" => [ "Henry Tandey", "Battle of Cambrai (1918)", "Adolf Hitler" ],
                   "confirmed" => 3, "corrected" => 1, "unconfirmed" => 1, "dropped" => 1 }, result.check)
    assert_equal BigDecimal("0.004"), result.check_cost_usd
    assert_equal 9_000, result.check_tokens
    assert_equal result.check, result.to_settings("key")["check"]
  end

  test "keeps the facts unchecked when the fact check fails" do
    result, = sourced_research(FakeChecker.new(error: Ai::Error.new("The fact check returned invalid JSON")))

    assert_equal 5, result.facts.size
    assert_equal({ "checked" => false }, result.check)
    assert_equal 0, result.check_cost_usd
  end

  test "stops when the provider is out of credit during the fact check" do
    assert_raises(Ai::OutOfCredits) { sourced_research(FakeChecker.new(error: Ai::OutOfCredits.new("no credit"))) }
  end

  test "source notes such as access dates are taken off the facts, so the script can't narrate them" do
    answer = { facts: [ "Tight hamstrings can pull on the pelvis (accessed 1 Dec 2026).",
                        "Short daily movement helps (reporting & clinical guidance synthesis, accessed 1 Dec 2026).",
                        "Breathing engages the core (National Geographic & Core stability, accessed 1 Dec 2026).",
                        "Sitting folds the hips (article discussion & reporting, accessed 1 Dec 2026)." ] }.to_json
    result = Ai::Researcher.new(picker: FakePicker.new, generator: FakeGenerator.new(answer), titles: FakeTitles.new({}), texts: FakeTexts.new({})).call(@project)

    assert_equal [ "Tight hamstrings can pull on the pelvis.", "Short daily movement helps.", "Breathing engages the core.",
                   "Sitting folds the hips." ], result.facts
  end

  test "an answer without facts is an error" do
    researcher = Ai::Researcher.new(picker: FakePicker.new, generator: FakeGenerator.new("{\"articles\": []}"), titles: FakeTitles.new({}), texts: FakeTexts.new({}))

    assert_raises(Ai::Error) { researcher.call(@project) }
  end

  test "the key changes with the brief or instructions, not with tone or length" do
    key = Ai::Researcher.key_for(@project)

    @project.tone = "casual"
    @project.target_length_minutes = 8
    assert_equal key, Ai::Researcher.key_for(@project)

    @project.instructions = "Focus on his naval career."
    assert_not_equal key, Ai::Researcher.key_for(@project)
  end

  test "the key keeps research from before types for a documentary, and changes with another type" do
    @project.instructions = nil
    old_key = Digest::SHA256.hexdigest([ @project.prompt, @project.instructions ].map(&:to_s).join("\n"))
    assert_equal old_key, Ai::Researcher.key_for(@project)

    @project.video_type = "mystery"
    assert_not_equal old_key, Ai::Researcher.key_for(@project)
  end
end
