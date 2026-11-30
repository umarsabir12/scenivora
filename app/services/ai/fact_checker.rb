module Ai
  # Checks research facts against the text of the Wikipedia articles the research named. The small
  # research model wrote some facts from memory: project 40 said Henry Tandey was born in 1877,
  # joined up in 1895 and died at 100, while his article says 1891, 1910 and 86. Here the model
  # only compares, and quotes the sentences it relied on; code then confirms each quote really is in
  # the article and holds every number of the fact, so a quote the model made up confirms nothing.
  class FactChecker
    # verdict: "supported", "corrected" or "not_found". fact: the article's version when corrected.
    # confirmed: the quotes were found in the articles and hold every number in the fact.
    Verdict = Data.define(:verdict, :fact, :confirmed)
    Check = Data.define(:verdicts, :total_tokens, :cost_usd)

    VERDICTS = %w[supported corrected not_found].freeze
    # A fact can join a few sentences ("wounded at the Somme in 1916 and at Passchendaele in 1917").
    MAX_QUOTES = 4
    # Shorter "quotes" ("in 1918") are found in almost any article and prove nothing.
    MIN_QUOTE_CHARS = 20
    SAME_CHARACTERS = { "‘" => "'", "’" => "'", "“" => '"', "”" => '"', "–" => "-", "—" => "-", "−" => "-" }.freeze

    PROMPT = <<~PROMPT.freeze
      You check the facts of a documentary script's research against Wikipedia articles. Compare each
      numbered fact with the articles given, and only with them: never with your own knowledge.

      Return only a JSON object:
      {"checks": [{"n": <the fact's number>,
                   "verdict": "supported" | "corrected" | "not_found",
                   "fact": "<the fact; when corrected, rewritten with the article's date, number, name or place>",
                   "quotes": ["<up to 4 sentences from the articles that support the fact, copied word for word>"]}]}

      - supported: the articles say the same, dates and numbers included.
      - corrected: the articles give a different date, number, name or place for it.
      - not_found: the articles don't say it either way. Give no quotes.
      - Copy quotes exactly as written in the article, without changing or shortening words inside them.
    PROMPT

    def initialize(generator: Ai::ResearchGenerator.new(model: Researcher.model))
      @generator = generator
    end

    # facts: strings. texts: { article title => its text }. Returns a Check with one Verdict per fact,
    # in order; a fact the model skipped counts as not found.
    def call(facts:, texts:)
      response = @generator.call(instructions: PROMPT, input: input_for(facts, texts), effort: "low")
      checks = parse_checks(response.text)
      haystack = normalize(texts.values.join("\n"))

      verdicts = facts.each_with_index.map do |fact, index|
        check = checks[index + 1] || {}
        verdict = check["verdict"].presence_in(VERDICTS) || "not_found"
        text = verdict == "corrected" && check["fact"].to_s.squish.presence || fact
        quotes = Array(check["quotes"]).map(&:to_s).first(MAX_QUOTES)
        Verdict.new(verdict: verdict, fact: text, confirmed: verdict != "not_found" && confirmed?(text, quotes, haystack))
      end
      Check.new(verdicts: verdicts, total_tokens: response.total_tokens, cost_usd: response.cost_usd)
    end

    # Each number in the text ("1,000" counts as 1000).
    def self.numbers_in(text)
      text.to_s.scan(/\d+(?:,\d{3})*/).map { |number| number.delete(",") }.uniq
    end

    private
      def input_for(facts, texts)
        numbered = facts.each_with_index.map { |fact, index| "#{index + 1}. #{fact}" }
        articles = texts.map { |title, text| "=== #{title} ===\n#{text}" }
        "Facts:\n#{numbered.join("\n")}\n\nArticles:\n#{articles.join("\n\n")}"
      end

      # { fact number => its check }.
      def parse_checks(text)
        data = JSON.parse(text[/\{.*\}/m].to_s)
        raise Ai::Error, "The fact check returned no checks" unless data.is_a?(Hash) && data["checks"].is_a?(Array)

        data["checks"].select { |check| check.is_a?(Hash) }.to_h { |check| [ check["n"].to_i, check ] }
      rescue JSON::ParserError
        raise Ai::Error, "The fact check returned invalid JSON"
      end

      def confirmed?(fact, quotes, haystack)
        found = quotes.map { |quote| normalize(quote).sub(/[.,;:]+\z/, "") }.select { |quote| quote.length >= MIN_QUOTE_CHARS && haystack.include?(quote) }
        return false if found.empty?

        (self.class.numbers_in(fact) - self.class.numbers_in(found.join(" "))).empty?
      end

      # Same text whatever the quote marks, dashes, spacing or case.
      def normalize(text)
        text.to_s.gsub(/[‘’“”–—−]/, SAME_CHARACTERS).gsub(/\s+/, " ").strip.downcase
      end
  end
end
