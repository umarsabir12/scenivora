require "test_helper"

class Ai::FilmPlannerTest < ActiveSupport::TestCase
  class FakeGenerator
    attr_reader :args

    def initialize(reply)
      @reply = reply
    end

    def call(**args)
      @args = args
      Ai::ResearchGenerator::Result.new(text: "```json\n#{@reply.to_json}\n```", provider: "openai", model: "gpt-6.1-terra",
                                        total_tokens: 4_000, cost_usd: BigDecimal("0.008"), searches: 0)
    end
  end

  CAPTAIN = { "name" => "Old Captain", "description" => "A grey-bearded sea captain in a navy coat" }.freeze

  def plan(reply, seconds: 30, durations: [ 5, 10, 15, 20 ], characters: [ CAPTAIN ])
    generator = FakeGenerator.new(reply)
    [ Ai::FilmPlanner.new(generator: generator).call(brief: "A lighthouse keeper sees a ghost ship.", seconds: seconds,
                                                     durations: durations, characters: characters), generator ]
  end

  test "turns the plan into shots: narration, scene, length, character and whether it carries on" do
    result, generator = plan({ title: "The Ghost Ship",
                               shots: [ { narration: "The storm came at night.", scene: "A lighthouse on a cliff in a storm, slow push-in.",
                                          seconds: 5, character: nil, continues: true },
                                        { narration: "The captain climbed the stairs.", scene: "Old Captain climbs a spiral stair, lamp in hand.",
                                          seconds: 5, character: "old captain", continues: true },
                                        { narration: "Then he saw it.", scene: "A ship of light on black water, tracking shot.",
                                          seconds: 10, character: "Someone Else", continues: false } ] })

    assert_equal "The Ghost Ship", result.title
    assert_equal [ "The storm came at night.", "The captain climbed the stairs.", "Then he saw it." ], result.shots.map(&:narration)
    assert_equal [ 5, 5, 10 ], result.shots.map(&:duration)
    assert_equal [ nil, "Old Captain", nil ], result.shots.map(&:character)
    # The first shot always opens on its own start picture.
    assert_equal [ false, true, false ], result.shots.map(&:continues)
    assert_equal BigDecimal("0.008"), result.cost_usd

    assert_includes generator.args[:input], "A lighthouse keeper sees a ghost ship."
    assert_includes generator.args[:input], "- Old Captain: A grey-bearded sea captain in a navy coat"
    assert_includes generator.args[:instructions], "About 78 words of narration in all (30 seconds"
    assert_includes generator.args[:instructions], "one of: 5, 10, 15 or 20 seconds. Prefer 5 or 10 seconds"
    # 30 s: 3 shots at the longest preferred length, 6 at the shortest.
    assert_includes generator.args[:instructions], "Split it into 3 to 6 shots"
    assert_includes generator.args[:instructions], "mostly 5-second shots"
    assert_includes generator.args[:instructions], "a 5-second shot at most 12 words, a 10-second shot at most 25 words"
    assert_includes generator.args[:instructions], "his Companions (the Sahaba) are never shown"
    assert_includes generator.args[:instructions], "Start with the action: one clear movement"
    assert_includes generator.args[:instructions], "one person makes one move per shot"
  end

  test "a shot is never shorter than its line takes to say, and never longer than the engine offers" do
    long_line = ([ "word" ] * 20).join(" ") # about 8 s at 155 words a minute
    result, = plan({ title: "T", shots: [ { narration: long_line, scene: "A field.", seconds: 5 },
                                         { narration: ([ "word" ] * 90).join(" "), scene: "A sea.", seconds: 30 },
                                         { narration: "Short.", scene: "A door.", seconds: 7 } ] })

    assert_equal [ 10, 20, 10 ], result.shots.map(&:duration)
  end

  test "skips shots with no scene, caps the texts and falls back to the brief for a title" do
    result, = plan({ shots: [ { narration: "Nothing to see.", scene: "" }, { narration: "x " * 400, scene: "y " * 700, seconds: 5 } ] })

    assert_equal 1, result.shots.size
    assert_operator result.shots.first.narration.length, :<=, FilmShot::MAX_NARRATION
    assert_operator result.shots.first.prompt.length, :<=, Creation::MAX_VIDEO_PROMPT
    assert_equal "A lighthouse keeper sees a ghost ship.", result.title
  end

  test "says when the plan has no shots or isn't JSON" do
    assert_raises(Ai::Error) { plan({ title: "Empty", shots: [] }) }
    generator = Object.new
    def generator.call(**) = Ai::ResearchGenerator::Result.new(text: "Sorry", provider: "openai", model: "m", total_tokens: 1, cost_usd: 0, searches: 0)
    assert_raises(Ai::Error) { Ai::FilmPlanner.new(generator: generator).call(brief: "x", seconds: 30, durations: [ 5 ]) }
  end
end
