require "test_helper"

class Ai::LogicCheckTest < ActiveSupport::TestCase
  class FakeGenerator
    attr_reader :input

    def initialize(text) = @text = text

    def call(instructions:, input:, effort:)
      @input = input
      Ai::ResearchGenerator::Result.new(text: @text, provider: "openai", model: "gpt-6.1-terra", total_tokens: 900,
                                        cost_usd: BigDecimal("0.01"), searches: 0)
    end
  end

  test "rewrites only the paragraph whose maths is wrong" do
    reply = { problems: [ { paragraph: 2, kind: "wrong_maths", issue: "it is 50/50", fix: "HHT against TTH is an even match." } ] }.to_json
    generator = FakeGenerator.new(reply)

    result = Ai::LogicCheck.new(generator: generator).call(script: "Flip a coin.\n\nIn a long game TTH usually beats HHT.", brief: "Penney's game")

    assert_equal "Flip a coin.\n\nHHT against TTH is an even match.", result.text
    assert_equal [ 2 ], result.fixes.map { |fix| fix["paragraph"] }
    assert_match "[2] In a long game TTH usually beats HHT.", generator.input
  end

  test "runs only on a script that argues with numbers" do
    assert Ai::LogicCheck.needed?("THH wins three times out of four.")
    assert Ai::LogicCheck.needed?("Your odds are better.")
    assert_not Ai::LogicCheck.needed?("In 1526 the cavalry charged across the plain.")
  end
end
