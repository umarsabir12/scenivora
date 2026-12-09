require "test_helper"

class Ai::AiPictureCheckTest < ActiveSupport::TestCase
  class FakeGenerator
    attr_reader :args

    def initialize(text)
      @text = text
    end

    def call(**args)
      @args = args
      Ai::TextGenerator::Result.new(text: @text, provider: "openai", model: "gpt-4o-mini", total_tokens: 400, cost_usd: BigDecimal("0.0005"))
    end
  end

  def check(answer, period: "Finland, winter 1939-40.")
    generator = FakeGenerator.new(answer.is_a?(String) ? answer : answer.to_json)
    [ Ai::AiPictureCheck.new(generator: generator).call(jpeg: "jpeg", narration: "He waited in the snow.", period: period), generator ]
  end

  test "shows the picture with the narration and period, and passes a good one" do
    result, generator = check({ ok: true, problem: "ignored" })

    assert result.ok
    assert_equal "", result.problem
    assert_equal [ "jpeg" ], generator.args[:images]
    assert_equal "high", generator.args[:detail]
    assert_equal true, generator.args[:json]
    assert_includes generator.args[:user_prompt], "Narration: He waited in the snow.\nPeriod: Finland, winter 1939-40."
    assert_includes generator.args[:system_prompt], "writing of any kind"
  end

  test "a story with no period is set today, and a loose fit is never a reason to reject" do
    _, generator = check({ ok: true }, period: nil)

    assert_includes generator.args[:user_prompt], "Period: none, the story is set today."
    assert_includes generator.args[:system_prompt].squish, "modern people, clothes and places are right"
    assert_includes generator.args[:system_prompt].squish, "Never reject a picture that shows the shot's subject for being a loose, symbolic or simple fit"
    # Project 55's carriage, for Veblen's 1899 world, was flagged as "not suitable for a modern setting".
    assert_includes generator.args[:system_prompt].squish, "when the narration names a past year or era for this scene, things of that time are right too"
    # Project 52's Keynes sketch was flagged as "image of a real person".
    assert_includes generator.args[:system_prompt].squish, "never reject a picture for showing a real or famous person"
  end

  test "a drawn look is named, so a plain sketch isn't failed for lacking realism (project 51); a photo look isn't" do
    generator = FakeGenerator.new({ ok: true }.to_json)
    Ai::AiPictureCheck.new(generator: generator).call(jpeg: "jpeg", narration: "An old apartment feels fine.", look: "whiteboard")
    assert_includes generator.args[:user_prompt], "Look: Whiteboard sketch, a drawing."
    assert_includes generator.args[:user_prompt], "never a problem"
    assert_includes generator.args[:user_prompt], "Reject a photo of a physical whiteboard"

    Ai::AiPictureCheck.new(generator: generator).call(jpeg: "jpeg", narration: "An old apartment feels fine.", look: "photo")
    assert_not_includes generator.args[:user_prompt], "Look:"
  end

  test "says what is wrong with a bad one" do
    result, = check({ ok: false, problem: "  a modern assault rifle  " })

    assert_not result.ok
    assert_equal "a modern assault rifle", result.problem
  end

  test "an answer without ok, or not JSON, is an error" do
    assert_raises(Ai::Error) { check({ problem: "x" }) }
    assert_raises(Ai::Error) { check("Looks fine.") }
  end
end
