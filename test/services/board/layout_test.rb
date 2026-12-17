require "test_helper"

class Board::LayoutTest < ActiveSupport::TestCase
  def scene(page, *pieces)
    Board::Plan.scene("page" => page, "pieces" => pieces)
  end

  test "a new page per new idea, the same page while working on one" do
    layout = Board::Layout.new([
      scene("new", { "type" => "dice", "faces" => [ 3, 4 ], "total" => true }, { "type" => "write", "text" => "Why?", "big" => true }),
      scene("new", { "type" => "grid" }),
      scene("same", { "type" => "circle", "cell" => [ 1, 6 ] }, { "type" => "circle", "cell" => [ 6, 1 ] })
    ], width: 1080, height: 1920)

    assert_equal [ 0, 0, 1, 1, 1 ], layout.pieces.map(&:page)
    assert_equal [ 0, 0, 1, 2, 2 ], layout.pieces.map(&:scene)
    assert_equal 1, layout.page_after(2)
    assert_includes layout.pieces.last.svg(1.0), "<path"
  end

  test "a circle goes back to the grid when its own scene's writing has just spilled onto a new page" do
    sums = Array.new(3) { |i| { "type" => "write", "text" => "#{i} + 1 = #{i + 1}" } }
    layout = Board::Layout.new([ scene("new", { "type" => "grid" }), scene("same", *sums, { "type" => "circle", "cell" => [ 1, 6 ] }) ],
                               width: 1080, height: 1920)

    assert_equal [ 0, 0, 0, 1, 0 ], layout.pieces.map(&:page)
  end

  test "a circle before any grid is left out" do
    layout = Board::Layout.new([ scene("new", { "type" => "circle", "cell" => [ 1, 6 ] }, { "type" => "write", "text" => "1/6" }) ],
                               width: 1080, height: 1920)

    assert_equal [ 1 ], layout.pieces.map(&:index)
  end

  test "a full column moves on to the next, then to a new page" do
    sums = Array.new(12) { |i| { "type" => "write", "text" => "#{i} + 1 = #{i + 1}" } }
    plan = [ scene("new", *sums.first(6)), scene("same", *sums.last(6)) ]
    wide = Board::Layout.new(plan, width: 1920, height: 1080)
    tall = Board::Layout.new(plan, width: 1080, height: 1920)

    assert_equal [ 0 ] * 10 + [ 1 ] * 2, wide.pieces.map(&:page)
    assert_equal [ 0 ] * 7 + [ 1 ] * 5, tall.pieces.map(&:page)
  end

  test "a circle doesn't go back more than the page its scene started on" do
    layout = Board::Layout.new([ scene("new", { "type" => "grid" }), scene("new", { "type" => "write", "text" => "1/36" }),
                                 scene("same", { "type" => "circle", "cell" => [ 6, 6 ] }) ], width: 1080, height: 1920)

    assert_equal [ 0, 1 ], layout.pieces.map(&:page)
  end

  test "points are plotted on the graph already up, and left out off its axes or with no graph" do
    layout = Board::Layout.new([ scene("new", { "type" => "point", "x" => 0, "y" => 1 }),
                                 scene("new", { "type" => "graph", "x" => [ -1, 3 ], "y" => [ 0, 6 ], "lines" => [ { "b" => 2, "c" => 1 } ] }),
                                 scene("same", { "type" => "point", "x" => 1, "y" => 3, "label" => "(1, 3)" }, { "type" => "point", "x" => 9, "y" => 3 }) ],
                               width: 1080, height: 1920)

    assert_equal [ [ 1, 0 ], [ 2, 0 ] ], layout.pieces.map { |piece| [ piece.scene, piece.index ] }
    assert_includes layout.pieces.last.svg(1.0), "(1, 3)"
  end

  test "every kind of piece draws, part way and finished, in both shapes" do
    pieces = [ { "type" => "write", "text" => "x = 2" }, { "type" => "dice", "faces" => [ 1, 2 ], "total" => true },
               { "type" => "coins", "sides" => %w[H T] }, { "type" => "fraction", "top" => 2, "bottom" => 4, "simplify" => true },
               { "type" => "grid" }, { "type" => "circle", "cell" => [ 1, 1 ] }, { "type" => "number_line", "from" => -2, "to" => 2 },
               { "type" => "shape", "shape" => "right_triangle", "sides" => %w[3 4 5] }, { "type" => "shape", "shape" => "circle", "sides" => [ "r" ] },
               { "type" => "shape", "shape" => "triangle", "angles" => %w[a b c] }, { "type" => "shape", "shape" => "rectangle", "sides" => %w[8 3] },
               { "type" => "graph", "lines" => [ { "a" => 1, "label" => "y = x²" } ], "points" => [ { "x" => 1, "y" => 1, "label" => "A" } ] },
               { "type" => "bars", "bars" => [ { "label" => "A", "value" => 1 }, { "label" => "B", "value" => 2 } ] },
               { "type" => "pie", "parts" => 6, "shaded" => 1 }, { "type" => "dots", "rows" => 2, "columns" => 5 } ]
    plan = pieces.each_slice(3).map { |slice| scene("new", *slice) }

    [ [ 1080, 1920 ], [ 1920, 1080 ] ].each do |width, height|
      layout = Board::Layout.new(plan, width: width, height: height)
      assert_equal pieces.size, layout.pieces.size
      layout.pieces.each do |piece|
        assert_kind_of String, piece.svg(0.4)
        assert_match(/<(?:path|text|circle|rect)/, piece.svg(1.0), "piece #{piece.scene}/#{piece.index}")
      end
    end
  end

  test "draws the same every time" do
    plan = [ scene("new", { "type" => "dice", "faces" => [ 1, 6 ] }) ]

    assert_equal Board::Layout.new(plan, width: 1080, height: 1920).pieces.first.svg(0.5),
      Board::Layout.new(plan, width: 1080, height: 1920).pieces.first.svg(0.5)
  end
end
