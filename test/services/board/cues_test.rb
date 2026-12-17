require "test_helper"

class Board::CuesTest < ActiveSupport::TestCase
  WORDS = "A total of seven has six ways. One and six. Two and five.".split.each_with_index.map { |word, i| [ word, i * 400, i * 400 + 300 ] }

  test "draws each piece as its cue is said, ignoring case and punctuation" do
    starts = Board::Cues.starts([ "total of seven", "one and six", "Two and five" ], [ 0.5, 0.5, 0.5 ], WORDS, 6.0)

    assert_equal [ 0.4, 2.8, 4.0 ], starts
  end

  test "a cue not found is drawn between its neighbours, and nothing starts too late to finish" do
    starts = Board::Cues.starts([ "total of seven", "not said", "two and five", "also not said" ], [ 0.5, 0.5, 0.5, 2.0 ], WORDS, 6.0)

    assert_equal 0.4, starts[0]
    assert_in_delta 2.2, starts[1]
    assert_equal 4.0, starts[2]
    assert_equal 4.15, starts[3]
  end

  test "pieces keep their order even when cues repeat" do
    starts = Board::Cues.starts([ "six", "six", "six" ], [ 0.3, 0.3, 0.3 ], WORDS, 6.0)

    assert_equal [ 2.0, 3.6, 3.75 ], starts.map { |time| time.round(2) }
  end
end
