require "test_helper"

class Board::PlanTest < ActiveSupport::TestCase
  test "keeps a true written sum and drops a wrong one" do
    scene = Board::Plan.scene("page" => "same", "pieces" => [
      { "type" => "write", "text" => "6 × 6 = 36", "cue" => "six times six" },
      { "type" => "write", "text" => "6 × 6 = 35", "cue" => "six times six" },
      { "type" => "write", "text" => "1 − 1/6 = 5/6", "cue" => "five sixths" },
      { "type" => "write", "text" => "(2 + 3) × 2 = 10", "cue" => "ten" },
      { "type" => "write", "text" => "Why?", "big" => true, "cue" => "why" },
      { "type" => "write", "text" => "6 x 6 = 36" },
      { "type" => "write", "text" => "x = 2" }
    ])

    assert_equal "same", scene.page
    assert_equal [ "6 × 6 = 36", "1 − 1/6 = 5/6", "(2 + 3) × 2 = 10", "Why?", "6 x 6 = 36", "x = 2" ], scene.pieces.map { |piece| piece["text"] }
    assert scene.pieces[3]["big"]
  end

  test "works out the maths itself: a fraction's simplest form, and only real dice and coins" do
    scene = Board::Plan.scene("pieces" => [
      { "type" => "fraction", "top" => 6, "bottom" => 36, "simplify" => true },
      { "type" => "fraction", "top" => 1, "bottom" => 6, "simplify" => true },
      { "type" => "fraction", "top" => 1, "bottom" => 0 },
      { "type" => "dice", "faces" => [ 3, 4 ], "total" => true },
      { "type" => "dice", "faces" => [ 7 ] },
      { "type" => "coins", "sides" => %w[heads T] },
      { "type" => "coins", "sides" => %w[X] },
      { "type" => "circle", "cell" => [ 1, 6 ] },
      { "type" => "circle", "cell" => [ 0, 6 ] },
      { "type" => "number_line", "marks" => [ { "value" => "1/6", "label" => "1/6" }, { "value" => 2 } ] },
      { "type" => "picture", "text" => "a cat" }
    ])

    assert_equal "new", scene.page
    assert_equal %w[fraction fraction dice coins circle number_line], scene.pieces.map(&:type)
    assert_equal [ 1, 6 ], scene.pieces[0]["simplified"]
    assert_nil scene.pieces[1]["simplified"]
    assert scene.pieces[2]["total"]
    assert_equal %w[H T], scene.pieces[3]["sides"]
    assert_equal [ { "value" => 0.1667, "label" => "1/6" } ], scene.pieces[5]["marks"]
  end

  test "geometry and graphs are checked too: Pythagoras, a triangle's angles, squares in a written sum" do
    scene = Board::Plan.scene("pieces" => [
      { "type" => "shape", "shape" => "right_triangle", "sides" => %w[3 4 5] },
      { "type" => "shape", "shape" => "right_triangle", "sides" => %w[3 4 6] },
      { "type" => "shape", "shape" => "right_triangle", "sides" => %w[a b c] },
      { "type" => "shape", "shape" => "triangle", "angles" => [ "50°", "60°", "70°" ] },
      { "type" => "shape", "shape" => "triangle", "angles" => [ "60°", "60°", "70°" ] },
      { "type" => "shape", "shape" => "hexagon" },
      { "type" => "write", "text" => "3² + 4² = 5²" },
      { "type" => "write", "text" => "3² + 4² = 6²" }
    ])

    assert_equal [ %w[3 4 5], %w[a b c] ], scene.pieces.select { |piece| piece.type == "shape" && piece["sides"].any? }.map { |piece| piece["sides"] }
    assert_equal [ [ "50°", "60°", "70°" ] ], scene.pieces.map { |piece| piece["angles"] }.compact.reject(&:empty?)
    assert_equal [ "3² + 4² = 5²" ], scene.pieces.select { |piece| piece.type == "write" }.map { |piece| piece["text"] }
  end

  test "graphs, bars, pies, dots and number lines keep only what can be drawn" do
    scene = Board::Plan.scene("pieces" => [
      { "type" => "graph", "x" => [ -3, 3 ], "lines" => [ { "b" => 2, "c" => 1, "label" => "y = 2x + 1" }, { "a" => "x" } ],
        "points" => [ { "x" => 1, "y" => 3 }, { "x" => 9, "y" => 0 } ] },
      { "type" => "graph", "lines" => [] },
      { "type" => "bars", "bars" => [ { "label" => "Mon", "value" => 3 }, { "label" => "Tue", "value" => -1 }, { "label" => "Wed", "value" => 5 } ] },
      { "type" => "bars", "bars" => [ { "label" => "Mon", "value" => 3 } ] },
      { "type" => "pie", "parts" => 8, "shaded" => 3 },
      { "type" => "pie", "parts" => 4, "shaded" => 5 },
      { "type" => "dots", "rows" => 3, "columns" => 4 },
      { "type" => "number_line", "from" => -3, "to" => 3, "marks" => [ { "value" => "-2", "label" => "-2" }, { "value" => 7 } ] }
    ])

    assert_equal %w[graph bars pie dots number_line], scene.pieces.map(&:type)
    graph = scene.pieces.first
    assert_equal [ { "a" => 0.0, "b" => 2.0, "c" => 1.0, "label" => "y = 2x + 1" } ], graph["lines"]
    assert_equal [ 1.0 ], graph["points"].map { |point| point["x"] }
    assert_equal [ "Mon", "Wed" ], scene.pieces[1]["bars"].map { |bar| bar["label"] }
    assert_equal [ -2.0 ], scene.pieces.last["marks"].map { |mark| mark["value"] }
  end

  test "goes back to what it stored" do
    scene = Board::Plan.scene("page" => "new", "pieces" => [ { "type" => "dice", "faces" => [ 6, 6 ], "total" => true, "cue" => "Six and six", "color" => "pink" } ])

    assert_equal scene, Board::Plan.scene(scene.to_h)
  end
end
