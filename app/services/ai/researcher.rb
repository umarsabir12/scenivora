module Ai
  # Researches a video's topic on Wikipedia before the script is written, so the script tells what
  # really happened and names things that can be shown. The result is stored on the project and
  # reused by the script, the Director's plan and the picture library.
  class Researcher
    # visual_subjects: [{ "name", "kind", "article" (nil if none exists), "year" }].
    # uncertain: legends and single-source claims, to attribute or leave out.
    # story_check: whether the brief's own story holds up: { "status" => "verified" | "attributed" | "unverified", "note" }.
    # check: how the facts were checked: { "checked", "articles", "confirmed", "corrected", "unconfirmed" }.
    # check_cost_usd / check_tokens: the fact check's call, recorded apart from the research.
    # niche: the ResearchNiche key it searched. sources: how many of the facts' sources came from each
    # search site, and from sites outside the list ("outside"), which never count towards a fact.
    # niche_cost_usd: the niche picker's call.
    Research = Data.define(:facts, :articles, :visual_subjects, :uncertain, :story_check, :total_tokens, :cost_usd,
                           :searches, :dropped_articles, :check, :check_tokens, :check_cost_usd, :niche, :sources, :niche_cost_usd) do
      def initialize(story_check: { "status" => "verified", "note" => "" }, check: { "checked" => false }, check_tokens: 0,
                     check_cost_usd: 0, niche: ResearchNiche::GENERAL, sources: {}, niche_cost_usd: 0, **rest)
        super
      end

      def to_settings(key)
        { "key" => key, "facts" => facts, "articles" => articles, "visual_subjects" => visual_subjects, "uncertain" => uncertain,
          "story_check" => story_check, "check" => check, "niche" => niche, "sources" => sources }
      end
    end

    # Wikipedia first, then the video's niche sites (ResearchNiche, picked by Ai::NichePicker): at most 10,
    # all fitting the topic. One list of 14 news and history sites for every video researched a finance
    # Short on ESPN and History.com and kept 7 facts (project 50).
    STORY_STATUSES = %w[verified attributed unverified].freeze
    # A small model with a few searches is enough to gather facts and article titles: about $0.05
    # a video, against $0.40 with gpt-5.5. OPENAI_RESEARCH_MODEL overrides it.
    DEFAULT_MODEL = "gpt-6.1-terra".freeze
    MAX_SEARCHES = 6
    MAX_FACTS = 20
    MAX_ARTICLES = 12
    MAX_SUBJECTS = 25
    MAX_UNCERTAIN = 8
    KINDS = %w[person place ship building object document event].freeze
    # The channel rule: a fact needs two independent sources, unless its Wikipedia article confirms
    # it word for word (the article itself cites its sources).
    MIN_SOURCES = 2
    # The articles whose text the facts are checked against: the ones the facts cite most. With 3, true
    # events stated in a 4th article were dropped as "not confirmed by two sources" (Shackleton test,
    # 2026-12-07: 6 of 14 facts, including the boats' launch and the landing at King Haakon Bay).
    # The articles are free to fetch; the check reads about 60,000 tokens more, about $0.01.
    MAX_CHECKED_ARTICLES = 6
    # Facts asked for: a video of 3 minutes or more needs this many to tell its story without padding
    # (the same test kept 5 to 10). Shorter videos ask for MIN_FACTS_SHORT. Longer ones also research
    # with medium effort: at low effort it made 2 searches.
    LONG_VIDEO_MINUTES = 3
    MIN_FACTS_LONG = 15
    MIN_FACTS_SHORT = 8
    # The same publisher under two domains counts once.
    SAME_SOURCE = { "bbc.co.uk" => "bbc.com" }.freeze

    PROMPT = <<~PROMPT.freeze
      You research the topic of a faceless YouTube video before its script is written. Search English
      Wikipedia first for what really happened: the people, places, ships, buildings, objects,
      documents and events involved, with dates. Use the news and reference sites you can search for
      what Wikipedia leaves out, such as interviews and personal stories. Search only for what you
      are unsure of.

      Return only a JSON object:
      {"facts": [{"fact": "<a short fact with its date>",
                  "sources": ["<the full URL of each page you read that states it>"]}],
       "articles": ["<up to 12 exact English Wikipedia article titles about the topic's subjects>"],
       "visual_subjects": [{"name": "<a concrete thing a viewer could be shown, named in 2 to 5 words (a modest sedan, the street): a person, place, building, vehicle or everyday object; never a chart, graph, spreadsheet, table, icon, diagram, illustration or screen>",
                            "kind": "person" | "place" | "ship" | "building" | "object" | "document" | "event",
                            "article": "<its exact Wikipedia article title, or null>",
                            "year": "<the year that matters for this video, or null>"}],
       "uncertain": ["<legends, disputed or single-source claims, saying who claims them>"],
       "story_check": {"status": "verified" | "attributed" | "unverified",
                       "note": "<one sentence for the creator: what the sources say about the brief's own story>"}}

      Rules:
      - Up to 20 facts, in story order, one event each. Read the Wikipedia article of the main person, place or event
        first: take dates of birth, death, joining, ages and numbers from it, never from memory.
      - A fact's sources are only pages you actually read that state it. Two independent sources
        (Wikipedia and a news or reference site) are best. Use the niche's own sites, not only
        Wikipedia: most facts should cite one of them too.
      - Research the story the brief asks for: most facts are about that story and its moment.
        Add at most a few facts about what came before or after, as context.
      - A story someone told about themselves (in an interview, a book, a speech) is attributable:
        write it as a fact saying who told it, where and when ("In a 2016 interview, X said ...").
      - story_check: "verified" when reliable sources report the brief's story as fact, "attributed"
        when it rests on what someone said, "unverified" when you found no reliable source for it.
      - Facts only from your research, never from the brief alone: briefs can be wrong.
      - Visual subjects: up to 25 concrete, showable things (HMS Calypso, Mon Repos villa, a
        1922 newspaper), not ideas (exile, courage, legacy).
      - Use exact article titles, with the disambiguation in brackets when names are shared, e.g.
        'HMS Calypso (D61)'. Do not invent articles.
    PROMPT

    def self.model
      ENV["OPENAI_RESEARCH_MODEL"].presence || DEFAULT_MODEL
    end

    def initialize(generator: Ai::ResearchGenerator.new(model: Researcher.model), titles: Media::WikipediaTitles.new,
                   texts: Media::WikipediaText.new, checker: Ai::FactChecker.new, picker: Ai::NichePicker.new)
      @generator = generator
      @titles = titles
      @texts = texts
      @checker = checker
      @picker = picker
    end

    # Identifies "this brief": research is reused while the brief and instructions stay the same.
    # A documentary's key leaves the type out, so research from before types is still reused.
    def self.key_for(project)
      type = project.video_type.key
      parts = [ project.prompt, project.instructions ].map(&:to_s)
      parts << type unless type == "documentary"
      Digest::SHA256.hexdigest(parts.join("\n"))
    end

    def call(project)
      picked = @picker.call(brief: [ project.prompt, project.instructions ].compact_blank.join(". "), video_type: project.video_type.name)
      @niche = picked.niche
      response = @generator.call(instructions: PROMPT, input: input_for(project), domains: @niche.search_domains,
                                 max_searches: MAX_SEARCHES, effort: long?(project) ? "medium" : "low")
      data = parse_json(response.text)
      articles, subjects, dropped = with_real_articles(strings(data["articles"], MAX_ARTICLES), subjects_from(data["visual_subjects"]))
      facts = facts_from(data["facts"])
      uncertain = strings(data["uncertain"], MAX_UNCERTAIN)
      facts, doubted = without_doubted(facts, uncertain)
      confirmed, unconfirmed, check, cost = checked(facts, articles)

      Research.new(facts: confirmed, articles: articles, visual_subjects: subjects,
                   uncertain: uncertain + doubted + unconfirmed, story_check: story_check_from(data["story_check"]),
                   total_tokens: response.total_tokens, cost_usd: response.cost_usd, searches: response.searches,
                   dropped_articles: dropped, check: check, check_tokens: cost.total_tokens, check_cost_usd: cost.cost_usd,
                   niche: @niche.key, sources: tally(facts), niche_cost_usd: picked.cost_usd)
    end

    private
      Fact = Data.define(:text, :sources)
      NO_CHECK = Data.define(:total_tokens, :cost_usd).new(total_tokens: 0, cost_usd: 0)

      # Facts as { "fact", "sources" }, or plain strings (no sources).
      # Notes about the source the model sometimes tacks on, such as "(accessed 1 Dec 2026)" or
      # "(synthesis from sources, accessed ...)": project 44's script then opened "on a yoga mat in 2026".
      # The neck-pain test (2026-12-07) wrote "(Wikipedia: Forward head posture)" and "(Mayo Clinic; NHS)"
      # into facts the script would read out.
      SOURCE_NAMES = /Wikipedia|Britannica|Reuters|\bAP\b|Associated Press|BBC|Mayo Clinic|NHS|WHO|CDC|NIH|Investopedia|CNBC|
                      Smithsonian|National Geographic|History\.com|ESPN|Guardian|New York Times|Washington Post|NPR|NASA|
                      \bcites?\b|according to the|pathogenesis/x
      SOURCE_NOTE = /\s*\((?:[^()]*;\s*|[^()]*,\s*)?accessed\b[^()]*\)|\s*\((?:synthesis|reporting|article discussion)[^()]*\)|
                     \s*\((?=[^()]*(?:#{SOURCE_NAMES}))[^()]*\)/ix

      def facts_from(list)
        Array(list).filter_map do |item|
          text, sources = item.is_a?(Hash) ? [ item["fact"], item["sources"] ] : [ item, [] ]
          text = text.to_s.gsub(SOURCE_NOTE, "").squish.sub(/\.{2,}\z/, ".")
          Fact.new(text: text, sources: Array(sources).map(&:to_s)) if text.present?
        end.uniq(&:text).first(MAX_FACTS)
      end

      # Splits the facts into confirmed ones (the script tells them as fact) and unconfirmed ones (it
      # attributes them or leaves them out). A fact is confirmed when its Wikipedia article holds it
      # word for word (corrected to the article's version if the model got it wrong), or when two
      # independent sources state it and the article doesn't contradict it. A fact the article
      # contradicts and doesn't confirm is dropped. If the articles or the check can't be had, the
      # facts are kept unchecked, as before the check existed.
      def checked(facts, articles)
        titles = titles_to_check(facts, articles)
        texts = titles.any? ? @texts.fetch(titles) : {}
        return unchecked(facts, "the articles could not be fetched") if texts.empty?

        result = @checker.call(facts: facts.map(&:text), texts: texts)
        confirmed, unconfirmed, corrected = [], [], 0
        facts.zip(result.verdicts).each do |fact, verdict|
          if verdict.confirmed
            confirmed << verdict.fact
            corrected += 1 if verdict.verdict == "corrected"
          elsif verdict.verdict != "corrected" && independent_sources(fact.sources) >= MIN_SOURCES
            confirmed << fact.text
          elsif verdict.verdict != "corrected"
            unconfirmed << "Not confirmed by two sources: #{fact.text}"
          end
        end
        check = { "checked" => true, "articles" => texts.keys, "confirmed" => confirmed.size, "corrected" => corrected,
                  "unconfirmed" => unconfirmed.size, "dropped" => facts.size - confirmed.size - unconfirmed.size }
        [ confirmed, unconfirmed, check, result ]
      rescue Ai::OutOfCredits
        raise
      rescue Ai::Error => e
        unchecked(facts, e.message)
      end

      def unchecked(facts, reason)
        Rails.logger.warn("Research facts were not checked: #{reason}")
        [ facts.map(&:text), [], { "checked" => false }, NO_CHECK ]
      end

      # The Wikipedia articles the facts cite most, then the research's own article list.
      def titles_to_check(facts, articles)
        cited = facts.flat_map(&:sources).filter_map { |url| wikipedia_title(url) }.tally.sort_by { |_, count| -count }.map(&:first)
        (cited + articles).uniq.first(MAX_CHECKED_ARTICLES)
      end

      def wikipedia_title(url)
        uri = URI.parse(url)
        return unless uri.host == "en.wikipedia.org" && uri.path.start_with?("/wiki/")

        CGI.unescape(uri.path.delete_prefix("/wiki/")).tr("_", " ").presence
      rescue URI::InvalidURIError
        nil
      end

      # Facts the research itself lists as doubtful, moved to the doubtful ones: the neck-pain test kept
      # "about 10 pounds of extra load per inch" as a fact while calling the "10 pounds per inch" rule
      # uncertain. A fact is the same claim when it shares a number (not a year) and a word that means
      # something with a doubt.
      def without_doubted(facts, uncertain)
        doubted, kept = facts.partition { |fact| uncertain.any? { |doubt| same_claim?(fact.text, doubt) } }
        [ kept, doubted.map { |fact| "Doubted by the research itself: #{fact.text}" } ]
      end

      def same_claim?(fact, doubt)
        numbers = ->(text) { text.scan(/\d+(?:[.,]\d+)?/).reject { |number| number.match?(/\A(?:1[5-9]|20)\d\d\z/) } }
        words = ->(text) { text.downcase.scan(/[a-z]{5,}/).uniq - COMMON_WORDS }
        (numbers.call(fact) & numbers.call(doubt)).any? && (words.call(fact) & words.call(doubt)).any?
      end

      COMMON_WORDS = %w[about after before their there these those which while other could would should years first since
                        about around nearly almost under every claim claims source sources widely often reported].freeze

      def long?(project) = project.target_length_minutes.to_i >= LONG_VIDEO_MINUTES

      # Distinct publishers among the sources, counting only the sites research may search.
      def independent_sources(urls)
        urls.filter_map { |url| @niche.site_for(url) }.map { |site| SAME_SOURCE.fetch(site, site) }.uniq.size
      end

      # How many of the facts' sources came from each search site, and from elsewhere ("outside").
      def tally(facts)
        facts.flat_map(&:sources).map { |url| @niche.site_for(url) || "outside" }.tally
      end
      def input_for(project)
        type = project.video_type
        lines = [ "Video type: #{type.name}. #{type.research}", "Brief: #{project.prompt}",
                  "Niche: #{@niche.name}. Search only these sites: #{@niche.search_domains.join(", ")}." ]
        lines << "The creator's instructions: #{project.instructions}" if project.instructions.present?
        lines << "Target length: #{project.target_length_minutes} minutes"
        lines << "Facts: at least #{long?(project) ? MIN_FACTS_LONG : MIN_FACTS_SHORT}, up to #{MAX_FACTS}, covering the whole story."
        lines.join("\n")
      end

      def parse_json(text)
        data = JSON.parse(text[/\{.*\}/m].to_s)
        raise Ai::Error, "Research returned no facts" unless data.is_a?(Hash) && data["facts"].is_a?(Array)

        data
      rescue JSON::ParserError
        raise Ai::Error, "Research returned invalid JSON"
      end

      def strings(list, limit)
        Array(list).map { |item| item.to_s.squish }.reject(&:empty?).uniq.first(limit)
      end

      # A missing or unknown status counts as verified, so research from before this check behaves as before.
      def story_check_from(check)
        check = {} unless check.is_a?(Hash)
        { "status" => check["status"].presence_in(STORY_STATUSES) || "verified", "note" => check["note"].to_s.squish.first(300) }
      end

      # A graphic isn't something to show: project 52's research listed "Monthly budget spreadsheet",
      # "Graph of consumption vs. disposable income", "Icons for recurring costs" and "Stacked bar
      # showing raise split", the script named one in every paragraph ("A stacked bar showing ... makes
      # the idea simple"), and the pictures came out covered in writing.
      GRAPHIC = /\b(?:charts?|graphs?|spreadsheets?|tables?\s+(?:of|showing)|icons?|diagrams?|illustrations?|infographics?|
                  stacked\s+bars?|bar\s+(?:charts?|graphs?)|screens?\s+(?:showing|displaying)|slides?|
                  leaflets?|brochures?|pamphlets?|handouts?|information\s+sheets?)\b/ix

      def subjects_from(list)
        Array(list).filter_map do |subject|
          next unless subject.is_a?(Hash) && subject["name"].to_s.squish.present?
          next if subject["name"].to_s.match?(GRAPHIC)

          { "name" => subject["name"].to_s.squish, "kind" => subject["kind"].presence_in(KINDS) || "object",
            "article" => subject["article"].to_s.squish.presence, "year" => subject["year"].to_s.squish.presence }
        end.uniq { |subject| subject["name"].downcase }.first(MAX_SUBJECTS)
      end

      # Real titles only (after redirects). A subject whose article doesn't exist keeps its name.
      # If Wikipedia can't be reached, the titles are kept as given.
      def with_real_articles(articles, subjects)
        real = @titles.resolve(articles + subjects.filter_map { |subject| subject["article"] })
        fix = ->(title) { real.fetch(title, title) }
        dropped = real.select { |_, found| found.nil? }.keys

        [ articles.filter_map(&fix).uniq, subjects.map { |subject| subject.merge("article" => subject["article"] && fix.call(subject["article"])) },
          dropped ]
      rescue Media::Error => e
        Rails.logger.warn("Could not check research article titles: #{e.message}")
        [ articles, subjects, [] ]
      end
  end
end
