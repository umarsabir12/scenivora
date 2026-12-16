require "test_helper"

class Captions::WordTimingsTest < ActiveSupport::TestCase
  Track = Struct.new(:timings, :duration_ms)
  Script = Struct.new(:body)

  test "spreads each part's words across its measured span, longer words taking longer" do
    track = Track.new([ { "text" => "Hi there", "start_ms" => 0, "end_ms" => 1_000 },
                        { "text" => "Extraordinary", "start_ms" => 1_000, "end_ms" => 3_000 } ], 3_000)

    words = Captions::WordTimings.new(track, Script.new("ignored")).words

    assert_equal %w[Hi there Extraordinary], words.map(&:text)
    assert_equal [ 0, 333, 1_000 ], words.map(&:start_ms)
    assert_equal [ 333, 1_000, 3_000 ], words.map(&:end_ms)
    assert_not Captions::WordTimings.new(track, nil).approximate?
  end

  test "a part with the voice's own word timings uses them as they are, the rest are estimated" do
    track = Track.new([ { "text" => "Hi there", "start_ms" => 0, "end_ms" => 1_000, "words" => [ [ "Hi", 150, 300 ], [ "there", 420, 800 ] ] },
                        { "text" => "Extraordinary", "start_ms" => 1_000, "end_ms" => 3_000 } ], 3_000)

    words = Captions::WordTimings.new(track, nil).words

    assert_equal [ [ "Hi", 150, 300 ], [ "there", 420, 800 ], [ "Extraordinary", 1_000, 3_000 ] ], words.map { [ _1.text, _1.start_ms, _1.end_ms ] }
  end

  test "with measured pauses, words fill only the speech, and each pause falls after its clause" do
    # 0.3 s of silence before the speech, a pause after the comma, and 0.6 s of silence at the end.
    part = { "text" => "First words, then the rest.", "start_ms" => 0, "end_ms" => 4_000,
             "pauses" => [ [ 0, 300 ], [ 1_500, 1_900 ], [ 3_400, 4_000 ] ] }

    words = Captions::WordTimings.new(Track.new([ part ], 4_000), nil).words

    assert_equal 300, words.first.start_ms, "not during the lead-in silence"
    assert_equal 1_500, words.second.end_ms, "\"words,\" ends as the pause starts"
    assert_equal 1_900, words.third.start_ms, "\"then\" starts as it ends"
    assert_equal 3_400, words.last.end_ms, "not through the silent end"
  end

  test "a pause far from any clause break is a breath, and a number takes longer than its letters" do
    part = { "text" => "In 711 he crossed the sea", "start_ms" => 0, "end_ms" => 3_000, "pauses" => [ [ 1_400, 1_600 ] ] }

    words = Captions::WordTimings.new(Track.new([ part ], 3_000), nil).words

    assert_equal 0, words.first.start_ms
    assert_equal 3_000, words.last.end_ms
    assert_operator words.second.end_ms - words.second.start_ms, :>, words.third.end_ms - words.third.start_ms + 300,
                    "\"711\" is spoken as \"seven hundred eleven\""
  end

  test "each part keeps the silences inside it, cut at its edges" do
    timings = [ { "text" => "One.", "start_ms" => 0, "end_ms" => 1_000 }, { "text" => "Two.", "start_ms" => 1_000, "end_ms" => 2_000 } ]

    parts = Captions::WordTimings.add_pauses(timings, [ [ 0, 100 ], [ 800, 1_150 ], [ 1_900, 2_000 ] ])

    assert_equal [ [ [ 0, 100 ], [ 800, 1_000 ] ], [ [ 1_000, 1_150 ], [ 1_900, 2_000 ] ] ], parts.map { |part| part["pauses"] }
  end

  test "without part timings, spreads the script across the whole narration and says so" do
    timings = Captions::WordTimings.new(Track.new([], 4_000), Script.new("one two three"))

    assert timings.approximate?
    words = timings.words
    assert_equal 0, words.first.start_ms
    assert_equal 4_000, words.last.end_ms
  end
end
