require "test_helper"

class Ai::CharacterDescriberTest < ActiveSupport::TestCase
  class FakeGenerator
    attr_reader :system_prompt, :user_prompt

    def initialize(text)
      @text = text
    end

    def call(system_prompt:, user_prompt:, temperature:)
      @system_prompt = system_prompt
      @user_prompt = user_prompt
      Ai::TextGenerator::Result.new(text: @text, provider: "openai", model: "gpt-4o-mini", total_tokens: 300,
                                    cost_usd: BigDecimal("0.0001"))
    end
  end

  test "describes the character from its name, with its cost" do
    generator = FakeGenerator.new(%("A weathered sea captain in his sixties, white beard, navy peacoat."\n))

    result = Ai::CharacterDescriber.new(generator: generator).call(name: " Old Captain ")

    assert_equal "A weathered sea captain in his sixties, white beard, navy peacoat.", result.description
    assert_equal [ "openai", "gpt-4o-mini", BigDecimal("0.0001") ], [ result.provider, result.model, result.cost_usd ]
    assert_equal "Name: Old Captain", generator.user_prompt
    assert_includes generator.system_prompt, "Take hints from the name"
    assert_includes generator.system_prompt.squish, "describe an unnamed person in a similar role"
  end

  test "the user's notes are kept and sent along" do
    generator = FakeGenerator.new("A nurse in her twenties with a red scarf.")

    Ai::CharacterDescriber.new(generator: generator).call(name: "Nurse Amina", notes: "red scarf")

    assert_equal "Name: Nurse Amina\nNotes: red scarf", generator.user_prompt
  end

  test "a figure who is never drawn is refused" do
    assert_raises(Ai::CharacterDescriber::Refused) do
      Ai::CharacterDescriber.new(generator: FakeGenerator.new("NO.")).call(name: "Abu Bakr")
    end
  end
end
