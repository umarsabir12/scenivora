require "test_helper"

class Ai::PeriodLookTest < ActiveSupport::TestCase
  class FakeGenerator
    attr_reader :args

    def initialize(text)
      @text = text
    end

    def call(**args)
      @args = args
      Ai::TextGenerator::Result.new(text: @text, provider: "openai", model: "gpt-4o-mini", total_tokens: 700, cost_usd: BigDecimal("0.0002"))
    end
  end

  test "writes one line on the period from the topic and research facts" do
    generator = FakeGenerator.new("  \"Finland, winter 1939-40; white snow smocks over grey uniforms. Never: modern rifles.\"\n")
    result = Ai::PeriodLook.new(generator: generator).call(topic: "Simo Häyhä",
                                                           research: { "facts" => [ "The Winter War began on 30 November 1939." ] })

    assert_equal "Finland, winter 1939-40; white snow smocks over grey uniforms. Never: modern rifles. " \
                 "#{Ai::PeriodLook::NOTHING_MODERN} #{Ai::PeriodLook::NO_GUNS}", result.text
    assert_equal BigDecimal("0.0002"), result.cost_usd
    assert_includes generator.args[:user_prompt], "Topic: Simo Häyhä"
    assert_includes generator.args[:user_prompt], "- The Winter War began on 30 November 1939."
    assert_includes generator.args[:system_prompt], "at most 20 words"
    assert_includes generator.args[:system_prompt], "No places within the country, no season, weather"
  end

  test "a long answer loses whole sentences, never half its Never: list" do
    long = "#{"Snow lies on the pine forest of the Kollaa front. " * 14}Never: modern rifles, other uniforms."
    text = Ai::PeriodLook.new(generator: FakeGenerator.new(long)).call(topic: "x", research: {}).text

    tag = text.delete_suffix(" #{Ai::PeriodLook::NOTHING_MODERN}")
    assert_operator tag.length, :<=, Ai::PeriodLook::MAX_CHARACTERS
    assert tag.end_with?("Kollaa front.")
  end

  test "a story about fighting keeps guns out of its AI pictures; a peaceful one says nothing of them" do
    war = Ai::PeriodLook.new(generator: FakeGenerator.new("Finland, winter 1939-40. Never: modern clothing."))
                        .call(topic: "Simo Häyhä", research: { "facts" => [ "He served as a sniper in the Winter War." ] })
    assert war.text.end_with?(Ai::PeriodLook::NO_GUNS)

    calm = Ai::PeriodLook.new(generator: FakeGenerator.new("Boston, January 1919. Never: cars after 1919."))
                         .call(topic: "The Great Molasses Flood", research: { "facts" => [ "A tank burst in Boston." ] })
    assert_not_includes calm.text, "guns"
  end

  test "an empty answer is an error" do
    assert_raises(Ai::Error) { Ai::PeriodLook.new(generator: FakeGenerator.new("  ")).call(topic: "x", research: {}) }
  end
end
