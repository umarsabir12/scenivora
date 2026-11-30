require "test_helper"

class Ai::FactCheckerTest < ActiveSupport::TestCase
  class FakeGenerator
    attr_reader :args

    def initialize(text)
      @text = text
    end

    def call(**args)
      @args = args
      Ai::ResearchGenerator::Result.new(text: @text, provider: "openai", model: "gpt-5-mini", total_tokens: 12_000,
                                        cost_usd: BigDecimal("0.005"), searches: 0)
    end
  end

  ARTICLE = "Henry James Tandey, (born Tandy, 30 August 1891 – 20 December 1977) was a British soldier. " \
            "Tandey enlisted into the Green Howards on 12 August 1910. Tandey died in 1977, childless, at the age of 86.".freeze

  FACTS = [ "Henry Tandey was born on 30 June 1877.", "Tandey enlisted in the Green Howards in 1910.",
            "Tandey died aged 100.", "Tandey met the King in 1920.", "Tandey was born in Leamington." ].freeze

  def check(checks)
    generator = FakeGenerator.new("```json\n#{{ checks: checks }.to_json}\n```")
    [ Ai::FactChecker.new(generator: generator).call(facts: FACTS, texts: { "Henry Tandey" => ARTICLE }), generator ]
  end

  test "confirms a fact only when its quotes are in the article and hold every number of it" do
    result, generator = check([
      # Corrected, quoted with different dashes and quote marks than the article, and a trailing period.
      { n: 1, verdict: "corrected", fact: "Henry Tandey was born on 30 August 1891.",
        quotes: [ "Henry James Tandey, (born Tandy, 30 August 1891 - 20 December 1977) was a British soldier." ] },
      { n: 2, verdict: "supported", quotes: [ "Tandey enlisted into the Green Howards on 12 August 1910" ] },
      # A quote that isn't in the article confirms nothing.
      { n: 3, verdict: "corrected", fact: "Tandey died aged 86.", quotes: [ "Tandey died in 1977 at the grand age of 86." ] },
      { n: 4, verdict: "not_found", quotes: [] },
      # The quote is real but too short to prove anything.
      { n: 5, verdict: "supported", quotes: [ "Henry James" ] }
    ])

    assert_equal [ [ "corrected", "Henry Tandey was born on 30 August 1891.", true ],
                   [ "supported", "Tandey enlisted in the Green Howards in 1910.", true ],
                   [ "corrected", "Tandey died aged 86.", false ],
                   [ "not_found", "Tandey met the King in 1920.", false ],
                   [ "supported", "Tandey was born in Leamington.", false ] ],
                 result.verdicts.map { |verdict| [ verdict.verdict, verdict.fact, verdict.confirmed ] }
    assert_equal BigDecimal("0.005"), result.cost_usd
    assert_includes generator.args[:input], "1. Henry Tandey was born on 30 June 1877."
    assert_includes generator.args[:input], "=== Henry Tandey ===\n#{ARTICLE}"
    assert_nil generator.args[:domains]
  end

  test "a quote that misses one of the fact's numbers doesn't confirm it" do
    result, = check([ { n: 2, verdict: "supported", fact: "x", quotes: [ "Tandey died in 1977, childless, at the age of 86" ] } ])

    assert_not result.verdicts[1].confirmed
  end

  test "a fact the model skipped counts as not found" do
    result, = check([])

    assert_equal [ "not_found" ] * 5, result.verdicts.map(&:verdict)
    assert_equal FACTS, result.verdicts.map(&:fact)
  end

  test "an answer that isn't the JSON asked for is an error" do
    generator = FakeGenerator.new("Sorry, I can't.")

    assert_raises(Ai::Error) { Ai::FactChecker.new(generator: generator).call(facts: FACTS, texts: { "A" => "text" }) }
  end

  test "reads numbers with thousands separators as one number" do
    assert_equal [ "1918", "36000", "28" ], Ai::FactChecker.numbers_in("In 1918, 36,000 men fell; 28 September 1918.")
  end
end
