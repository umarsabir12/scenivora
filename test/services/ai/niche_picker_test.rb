require "test_helper"

class Ai::NichePickerTest < ActiveSupport::TestCase
  class FakeGenerator
    attr_reader :system_prompt, :user_prompt

    def initialize(text, error: nil)
      @text = text
      @error = error
    end

    def call(system_prompt:, user_prompt:, temperature:, json:)
      raise @error if @error

      @system_prompt = system_prompt
      @user_prompt = user_prompt
      Ai::TextGenerator::Result.new(text: @text, provider: "openai", model: "gpt-4o-mini", total_tokens: 200, cost_usd: BigDecimal("0.0001"))
    end
  end

  test "picks one niche from the list, from the brief and video type" do
    generator = FakeGenerator.new(%({"niche": "finance"}))

    result = Ai::NichePicker.new(generator: generator).call(brief: "Warren Buffett's $200 billion mistake", video_type: "Documentary")

    assert_equal "finance", result.niche.key
    assert_equal BigDecimal("0.0001"), result.cost_usd
    assert_includes generator.system_prompt, "- health: the body, medicine"
    assert_includes generator.user_prompt, "Video type: Documentary\nBrief: Warren Buffett's $200 billion mistake"
  end

  test "anything but a niche on the list, or a failed call, is general" do
    [ %({"niche": "cooking"}), %({"niche": ""}), "not json", %(["finance"]) ].each do |answer|
      assert_equal "general", Ai::NichePicker.new(generator: FakeGenerator.new(answer)).call(brief: "x").niche.key, answer
    end
    failed = Ai::NichePicker.new(generator: FakeGenerator.new("", error: Ai::Error.new("busy"))).call(brief: "x")
    assert_equal [ "general", 0 ], [ failed.niche.key, failed.cost_usd ]
  end
end
