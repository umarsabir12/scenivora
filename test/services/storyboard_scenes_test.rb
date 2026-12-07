require "test_helper"

class StoryboardScenesTest < ActiveSupport::TestCase
  test "one scene per paragraph, timed from its words at 150 a minute" do
    text = "#{"word " * 25}\n\n#{"word " * 15}\n\n\n#{"word " * 30}"

    scenes = StoryboardScenes.new(text, words_per_minute: 150).scenes

    assert_equal [ 1, 2, 3 ], scenes.map(&:position)
    assert_equal [ 10_000, 6_000, 12_000 ], scenes.map(&:duration_ms)
    assert_equal [ 0, 10_000, 16_000 ], scenes.map(&:start_ms)
  end

  test "a paragraph much longer than a shot is split at sentences" do
    short = "#{"word " * 9}end."
    long = "#{"word " * 19}end."
    scenes = StoryboardScenes.new([ short, short, long, short ].join(" ")).scenes

    assert_equal [ 20, 30 ], scenes.map { |scene| scene.text.split.size }
  end

  test "a Short changes picture every few seconds: its paragraphs split at about 15 words" do
    paragraph = "The rain came at dawn over the hills. Every road turned to mud by noon. " \
                "The carts stopped at the river. Nobody crossed before night fell on the camp."
    long = StoryboardScenes.new(paragraph).scenes
    short = StoryboardScenes.new(paragraph, short: true).scenes

    assert_equal 1, long.size
    assert_operator short.size, :>=, 2
    assert short.all? { |scene| scene.text.split.size <= StoryboardScenes::SHORT_WORDS_PER_PIECE + 8 }
    assert_equal paragraph, short.map(&:text).join(" ")
  end

  test "a first scene longer than the opening clip is cut to fit, at a sentence, else a comma, else a word" do
    two = "The king spoke on the radio that night. Britain listened in silence."
    assert_equal [ "The king spoke on the radio that night.", "Britain listened in silence." ],
                 StoryboardScenes.new(two, first_max_ms: 4_000).scenes.map(&:text)

    one = "In a broadcast heard across the whole empire on a cold December night in 1936, the former king explained " \
          "slowly and carefully why he could not carry the heavy burden of the crown without the woman he loved"
    parts = StoryboardScenes.new(one, first_max_ms: 9_500).scenes.map(&:text)
    assert_equal "In a broadcast heard across the whole empire on a cold December night in 1936,", parts.first
    assert_equal one, parts.join(" ")
    assert_operator StoryboardScenes.estimated_ms(parts.first), :<=, 9_500

    assert_equal [ two ], StoryboardScenes.new(two, first_max_ms: 9_500).scenes.map(&:text), "a first scene that fits stays whole"
  end

  test "a very short paragraph still gets a couple of seconds" do
    assert_equal StoryboardScenes::MIN_DURATION_MS, StoryboardScenes.new("Calypso.").scenes.first.duration_ms
  end

  test "joins scene texts back into a script, one paragraph each" do
    assert_equal "First shot.\n\nSecond shot.", StoryboardScenes.script_for([ " First  shot. ", "", "Second shot." ])
  end

  test "the first scene is never cut inside a quote (project 54)" do
    text = "How did Blockbuster look at Netflix, hear “fifty million dollars,” and still walk away? The answer is the stores."

    first, second = StoryboardScenes.new(text, first_max_ms: 3_600).scenes.map(&:text)

    assert_equal "How did Blockbuster look at Netflix,", first
    assert second.start_with?("hear “fifty million dollars,” and still walk away?")
  end
end
