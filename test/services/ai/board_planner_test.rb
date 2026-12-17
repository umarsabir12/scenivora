require "test_helper"

class Ai::BoardPlannerTest < ActiveSupport::TestCase
  Scene = Data.define(:position, :text)

  # Stands in for Ai::ResearchGenerator.
  class FakeGenerator
    attr_reader :input

    def initialize(text)
      @text = text
    end

    def call(instructions:, input:, effort:)
      @input = input
      Ai::ResearchGenerator::Result.new(text: @text, provider: "openai", model: "gpt-5.5", total_tokens: 900,
                                        cost_usd: BigDecimal("0.012"), searches: 0)
    end
  end

  test "one board per scene, checked, and a scene it skipped keeps the board as it is" do
    answer = { "beats" => [
      { "beat" => 1, "page" => "new", "pieces" => [ { "type" => "dice", "faces" => [ 3, 4 ], "total" => true, "cue" => "Roll two" },
                                                    { "type" => "write", "text" => "6 × 6 = 35", "cue" => "six" } ] }
    ] }.to_json
    generator = FakeGenerator.new("Here it is: #{answer}")
    scenes = [ Scene.new(position: 1, text: "Roll two dice."), Scene.new(position: 2, text: "Why?") ]

    result = Ai::BoardPlanner.new(generator: generator).call(topic: "Dice", scenes: scenes)

    assert_includes generator.input, "Beat 2: Why?"
    assert_equal [ "dice" ], result.scenes[1].pieces.map(&:type)
    assert_equal "same", result.scenes[2].page
    assert_empty result.scenes[2].pieces
    assert_equal BigDecimal("0.012"), result.cost_usd
  end

  test "an answer that isn't JSON is an error" do
    assert_raises(Ai::Error) do
      Ai::BoardPlanner.new(generator: FakeGenerator.new("Sorry")).call(topic: "Dice", scenes: [ Scene.new(position: 1, text: "Hi.") ])
    end
  end
end
