require "test_helper"

class Ai::ScriptCheckTest < ActiveSupport::TestCase
  class FakeGenerator
    attr_reader :args

    def initialize(text)
      @text = text
    end

    def call(**args)
      @args = args
      Ai::ResearchGenerator::Result.new(text: @text, provider: "openai", model: "gpt-5-mini", total_tokens: 2_500,
                                        cost_usd: BigDecimal("0.004"), searches: 0)
    end
  end

  SCRIPT = "Martin Luther King Jr. steps toward Nichelle Nichols.\n\n" \
           "Nichols has told Gene Roddenberry she will leave after season one.\n\n" \
           "So the question remains: what did King say to Uhura?".freeze
  RESEARCH = { "facts" => [ "1967: Nichols says King urged her not to quit Star Trek." ],
               "uncertain" => [ "Not confirmed by two sources: she planned to leave after season one." ],
               "story_check" => { "status" => "attributed", "note" => "Rests on Nichols's own account." } }.freeze

  def check(answer, script: SCRIPT)
    generator = FakeGenerator.new(answer.is_a?(String) ? answer : answer.to_json)
    [ Ai::ScriptCheck.new(generator: generator).call(script: script, research: RESEARCH), generator ]
  end

  test "sends the facts, the uncertain items and the numbered paragraphs, and applies each fix to its paragraph only (project 58)" do
    result, generator = check({ problems: [
      { paragraph: 2, kind: "uncertain_as_fact", issue: "season one is unconfirmed", fix: "Nichols has said she planned to leave the show." },
      { paragraph: 3, kind: "mixed_up", issue: "King spoke to Nichols, not Uhura", fix: "So what exactly did King say to Nichols that night?" }
    ] })

    paragraphs = result.text.split("\n\n")
    assert_equal "Martin Luther King Jr. steps toward Nichelle Nichols.", paragraphs.first
    assert_equal "Nichols has said she planned to leave the show.", paragraphs.second
    assert_equal "So what exactly did King say to Nichols that night?", paragraphs.third
    assert_equal %w[uncertain_as_fact mixed_up], result.fixes.pluck("kind")
    assert_equal "Nichols has told Gene Roddenberry she will leave after season one.", result.fixes.first["before"]
    assert_equal BigDecimal("0.004"), result.cost_usd
    assert_includes generator.args[:input], "- 1967: Nichols says King urged her not to quit Star Trek."
    assert_includes generator.args[:input], "Uncertain or not confirmed:\n- Not confirmed by two sources"
    assert_includes generator.args[:input], "The story itself: attributed. Rests on Nichols's own account."
    assert_includes generator.args[:input], "[3] So the question remains"
    assert_equal "low", generator.args[:effort]
  end

  test "ignores fixes it can't trust: no such paragraph, an unknown kind, blank, unchanged, much longer, or a second fix" do
    long = ([ "word" ] * 30).join(" ")
    result, = check({ problems: [
      { paragraph: 9, kind: "mixed_up", fix: "Nothing here." }, { paragraph: 1, kind: "style", fix: "Better words." },
      { paragraph: 1, kind: "not_in_research", fix: " " }, { paragraph: 1, kind: "not_in_research", fix: SCRIPT.split("\n\n").first },
      { paragraph: 2, kind: "not_in_research", fix: long }, "not a problem",
      { paragraph: 3, kind: "invented_mystery", fix: "King told her to stay." },
      { paragraph: 3, kind: "mixed_up", fix: "Something else." }
    ] })

    assert_equal [ 3 ], result.fixes.pluck("paragraph")
    assert_equal SCRIPT.split("\n\n").first(2) + [ "King told her to stay." ], result.text.split("\n\n")
  end

  test "a right script, or an answer that isn't JSON, is kept word for word" do
    assert_equal SCRIPT, check({ problems: [] }).first.text
    result, = check("I couldn't check this.")
    assert_equal SCRIPT, result.text
    assert_empty result.fixes
  end

  test "a fix that brings a source into the narration is dropped" do
    reply = { problems: [ { paragraph: 1, kind: "uncertain_as_fact", issue: "unconfirmed",
                            fix: "According to Wikipedia, THH wins 3 times in 4." } ] }.to_json
    generator = Class.new do
      define_method(:call) do |**|
        Ai::ResearchGenerator::Result.new(text: reply, provider: "openai", model: "x", total_tokens: 1, cost_usd: 0, searches: 0)
      end
    end.new

    result = Ai::ScriptCheck.new(generator: generator).call(script: "With that answer, THH wins 3 times in 4.", research: {})

    assert_equal "With that answer, THH wins 3 times in 4.", result.text
    assert_empty result.fixes
  end
end
