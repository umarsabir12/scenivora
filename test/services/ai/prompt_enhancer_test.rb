require "test_helper"

class Ai::PromptEnhancerTest < ActiveSupport::TestCase
  class FakeGenerator
    attr_reader :system_prompt, :user_prompt

    def initialize(text)
      @text = text
    end

    def call(system_prompt:, user_prompt:, temperature:)
      @system_prompt = system_prompt
      @user_prompt = user_prompt
      Ai::TextGenerator::Result.new(text: @text, provider: "openai", model: "gpt-4o-mini", total_tokens: 420,
                                    cost_usd: BigDecimal("0.00018"))
    end
  end

  test "sends the idea with the clip's length and shape, and returns the rewritten shot with its cost" do
    generator = FakeGenerator.new(%("Ottoman cavalry thunder across a dusty plain at golden hour as the camera tracks behind them."\n))

    result = Ai::PromptEnhancer.new(generator: generator).call(prompt: " cavalry charge ", duration: 10, shape: "portrait")

    assert_equal "Ottoman cavalry thunder across a dusty plain at golden hour as the camera tracks behind them.", result.prompt
    assert_equal [ "openai", "gpt-4o-mini", BigDecimal("0.00018") ], [ result.provider, result.model, result.cost_usd ]
    assert_includes generator.user_prompt, "Clip length: 10 seconds."
    assert_includes generator.user_prompt, "Shape: portrait."
    assert_includes generator.user_prompt, "Idea: cavalry charge"
    assert_not_includes generator.user_prompt, "starts from a picture"
    assert_includes generator.system_prompt.squish, "People the user named, real or famous ones included, keep their name"
    assert_includes generator.system_prompt.squish, "any other prophet, or his Companions are never shown at all"
    assert_includes generator.system_prompt.squish, "saint (wali) is never shown with a face"
  end

  test "with only a narration line, the scene is written from it, keeping on from the shot before" do
    generator = FakeGenerator.new("Hoplites brace behind their shields in a narrow pass as dust rises.")

    Ai::PromptEnhancer.new(generator: generator).call(prompt: " ", duration: 5, shape: "landscape",
                                                      narration: "For three days, they held the pass.", previous_scene: "A wide pass at dawn")

    assert_includes generator.user_prompt, "Narration over this clip: For three days, they held the pass."
    assert_includes generator.user_prompt, "The shot before: A wide pass at dawn"
    assert_includes generator.user_prompt, "Idea: none yet; write the shot from the narration."
    assert_includes generator.system_prompt, "Never put the narration's words on screen"
    assert_includes generator.system_prompt, "The Prophet Muhammad, any other prophet, or his Companions are never shown"
  end

  test "a clip from a picture asks for motion only, and an overlong answer is cut to the prompt limit" do
    generator = FakeGenerator.new("word " * 400)

    result = Ai::PromptEnhancer.new(generator: generator).call(prompt: "make it move", duration: 5, shape: "landscape",
                                                               starts_from_picture: true)

    assert_includes generator.user_prompt, "The clip starts from a picture the user chose."
    assert_operator result.prompt.length, :<=, Creation::MAX_VIDEO_PROMPT
  end
end
