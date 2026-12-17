module Board
  # Places every scene's pieces on the board, in order, the way a teacher fills one: top to bottom
  # down a column (one on a Short, two side by side on a long video), then a fresh page when it's
  # full or a scene asks for one. Pages are stacked down the board and the camera scrolls between
  # them (Board::Animator). Everything is worked out from the plan, so the storyboard's still and the
  # render's clip always agree.
  class Layout
    # A piece where it sits: its page, how long it takes to draw, and its drawing at progress p.
    Placed = Data.define(:scene, :index, :page, :duration, :draw) do
      def svg(p) = draw.call(p)
    end

    GAP = 36
    WRITE_SIZE = 92
    BIG_SIZE = 140
    DIE_SIZE = 170
    COIN_SIZE = 140
    FRACTION_SIZE = 150

    # The board is laid out at the size of a Short (1080 × 1920) or a long video (1920 × 1080) and
    # scaled to the frame, so pieces keep their proportions at any size.
    PORTRAIT = [ 1080, 1920 ].freeze
    LANDSCAPE = [ 1920, 1080 ].freeze

    # width, height: the frame's. board_width, board_height: the board's own, which every piece is placed in.
    attr_reader :pieces, :width, :height, :board_width, :board_height

    # scenes: Board::Plan::Scene for every scene of the video, in order.
    def initialize(scenes, width:, height:)
      @width, @height = width, height
      @board_width, @board_height = height > width ? PORTRAIT : LANDSCAPE
      @columns = column_spans
      @top, @bottom = writing_area
      @pieces = []
      @page = 0
      @column = 0
      @cursor = @top
      @grid = nil
      @graph = nil
      scenes.each_with_index { |scene, scene_index| place_scene(scene, scene_index) }
    end

    def for_scene(index) = @pieces.select { |piece| piece.scene == index }

    def before_scene(index) = @pieces.select { |piece| piece.scene < index }

    # The page the board shows at the end of a scene (the last page written on so far).
    def page_after(index)
      (before_scene(index + 1).last&.page) || 0
    end

    private
      def portrait? = @board_height > @board_width

      # The writing area's top and bottom, clear of the captions (a Short's sit about a quarter up).
      def writing_area
        portrait? ? [ 150, (@board_height * 0.68).round ] : [ 70, @board_height - 250 ]
      end

      def column_spans
        return [ [ 90, @board_width - 90 ] ] if portrait?

        middle = @board_width / 2
        [ [ 80, middle - 40 ], [ middle + 40, @board_width - 80 ] ]
      end

      def column_width = @columns[@column].last - @columns[@column].first

      def column_center = (@columns[@column].first + @columns[@column].last) / 2.0

      def area_height = @bottom - @top

      def page_empty? = @column.zero? && @cursor == @top

      def new_page
        return if page_empty?

        @page += 1
        @column = 0
        @cursor = @top
      end

      # Room for a piece this tall: the next column, else a new page.
      def make_room(height)
        return if @cursor + height <= @bottom || page_empty?

        if @column + 1 < @columns.size
          @column += 1
          @cursor = @top
        else
          new_page
        end
      end

      def place_scene(scene, scene_index)
        new_page if scene.page == "new"
        @scene_page = @page
        scene.pieces.each_with_index do |piece, index|
          seed = scene_index * 100 + index
          if piece.type == "circle"
            place_circle(piece, scene_index, index, seed)
          elsif piece.type == "point"
            place_point(piece, scene_index, index)
          else
            place_piece(piece, scene_index, index, seed)
          end
        end
      end

      def place_piece(piece, scene_index, index, seed)
        drawing = Drawing.new(seed)
        height, duration, draw = send("shape_#{piece.type}", piece, drawing)
        make_room(height)
        top = @cursor
        x = column_center
        page = @page
        @grid = [ page, grid_cells(x, top, piece) ] if piece.type == "grid"
        @graph = [ page, graph_position(x, top) ] if piece.type == "graph"
        @cursor += height + GAP
        offset = page * @board_height
        @pieces << Placed.new(scene: scene_index, index: index, page: page, duration: duration,
                              draw: ->(p) { %(<g transform="translate(0 #{offset + top})">#{draw.call(p, x)}</g>) })
      end

      # A ring round a cell of the last grid, on the grid's page: the camera goes back to it when this
      # scene's writing has just spilled onto a new page, but not further (scrolling back and forth
      # between pages lost the viewer). Nothing when there's no such grid.
      def place_circle(piece, scene_index, index, seed)
        page, cells = @grid
        return unless cells && page >= @scene_page

        cx, cy, size = cells.call(*piece["cell"])
        points = Drawing.new(seed).ring_points(cx, cy, size * 0.42, size * 0.37)
        offset = page * @board_height
        width = [ size / 20.0, 4 ].max
        @pieces << Placed.new(scene: scene_index, index: index, page: page, duration: 0.45,
                              draw: ->(p) { %(<g transform="translate(0 #{offset})">#{Drawing.stroke(points, Drawing.color("green"), width, p)}</g>) })
      end

      # A point on the last graph, under the same rule as a circle on the grid; nothing when there's no
      # such graph or the point is off its axes.
      def place_point(piece, scene_index, index)
        page, position = @graph
        return unless position && page >= @scene_page

        spot = position.call(piece["x"], piece["y"]) or return
        cx, cy = spot
        offset = page * @board_height
        pink = Drawing.color("pink")
        drawing = Drawing.new(scene_index * 100 + index)
        label = piece["label"]
        @pieces << Placed.new(scene: scene_index, index: index, page: page, duration: 0.5, draw: lambda do |p|
          svg = %(<circle cx="#{cx.round(1)}" cy="#{cy.round(1)}" r="#{(12 * [ p / 0.5, 1 ].min).round(1)}" fill="#{pink}"/>)
          svg += drawing.text(cx + 22, cy - 22, label, 44, pink, ((p - 0.4) / 0.6).clamp(0, 1), anchor: "start") if label.present?
          %(<g transform="translate(0 #{offset})">#{svg}</g>)
        end)
      end

      # Where a value sits on the graph just placed: page coordinates, or nil off its axes.
      def graph_position(center_x, top)
        px, py, (x_from, x_to), (y_from, y_to) = @graph_axes
        lambda do |x, y|
          [ center_x + px.call(x), top + 20 + py.call(y) ] if x.between?(x_from, x_to) && y.between?(y_from, y_to)
        end
      end

      # Each shape: [height, seconds to draw, ->(p, center_x) { svg with its top at 0 }].
      def shape_write(piece, drawing)
        size = fit(piece["big"] ? BIG_SIZE : WRITE_SIZE, piece["text"].length)
        color = Drawing.color(piece["color"] || (piece["big"] ? "yellow" : "white"))
        duration = (piece["text"].length * 0.06).clamp(0.35, 1.4)
        [ size * 1.25, duration, ->(p, x) { drawing.text(x, size, piece["text"], size, color, p) } ]
      end

      def shape_dice(piece, drawing)
        faces = piece["faces"]
        total = piece["total"] ? "= #{faces.sum}" : nil
        total_width = total ? Drawing.text_width("= 12", WRITE_SIZE * 1.2) + 30 : 0
        size = [ DIE_SIZE, (column_width - total_width - (faces.size - 1) * 30) / faces.size ].min
        color = Drawing.color(piece["color"])
        outlines = faces.map { |_| drawing.rounded_square_points(0, 0, size, size * 0.16) }
        row_width = faces.size * size + (faces.size - 1) * 30 + total_width
        draw = lambda do |p, x|
          left = x - row_width / 2
          svg = faces.each_with_index.map do |face, i|
            shift = left + i * (size + 30)
            local = ((p * (faces.size + (total ? 0.6 : 0)) - i)).clamp(0, 1)
            %(<g transform="translate(#{shift.round(1)} 0)">#{drawing.die(0, 0, size, face, color, local, outlines[i])}</g>)
          end.join
          if total
            local = ((p * (faces.size + 0.6) - faces.size) / 0.6).clamp(0, 1)
            svg << drawing.text(left + faces.size * (size + 30) + 10, size * 0.68, total, WRITE_SIZE * 1.2, Drawing.color("green"), local, anchor: "start")
          end
          svg
        end
        [ size, 0.55 * faces.size + (total ? 0.4 : 0), draw ]
      end

      def shape_coins(piece, drawing)
        sides = piece["sides"]
        size = [ COIN_SIZE, (column_width - (sides.size - 1) * 24) / sides.size ].min
        color = Drawing.color(piece["color"] || "yellow")
        rings = sides.map { |_| drawing.ring_points(size / 2.0, size / 2.0, size * 0.46, size * 0.46, overshoot: 0.05) }
        row_width = sides.size * size + (sides.size - 1) * 24
        draw = lambda do |p, x|
          left = x - row_width / 2
          sides.each_with_index.map do |side, i|
            local = (p * sides.size - i).clamp(0, 1)
            %(<g transform="translate(#{(left + i * (size + 24)).round(1)} 0)">) +
              Drawing.stroke(rings[i], color, size / 22.0, [ local / 0.7, 1 ].min) +
              drawing.text(size / 2.0, size * 0.68, side, size * 0.55, color, ((local - 0.7) / 0.3).clamp(0, 1)) + "</g>"
          end.join
        end
        [ size, 0.45 * sides.size, draw ]
      end

      # top over bottom, and "= a/b" when it simplifies.
      def shape_fraction(piece, drawing)
        parts = [ [ piece["top"], piece["bottom"] ] ]
        parts << piece["simplified"] if piece["simplified"]
        digits = parts.sum { |top, bottom| [ top.to_s.length, bottom.to_s.length ].max } + (parts.size - 1) * 1.6
        size = [ FRACTION_SIZE, column_width / (digits * Drawing::CHAR_WIDTH * 1.25 + 0.6) ].min
        color = Drawing.color(piece["color"])
        bars = parts.map { |top, bottom| width = [ top.to_s.length, bottom.to_s.length ].max * size * Drawing::CHAR_WIDTH + size * 0.4; [ width, drawing.line_points(0, 0, width, 0) ] }
        widths = bars.map(&:first)
        equals = size * 0.9
        total = widths.sum + (parts.size - 1) * equals
        draw = lambda do |p, x|
          left = x - total / 2
          parts.each_with_index.map do |(top, bottom), i|
            local = (p * parts.size - i).clamp(0, 1)
            width, bar = bars[i]
            middle = left + width / 2
            tint = i.positive? ? Drawing.color("yellow") : color
            svg = +""
            svg << drawing.text(left - equals / 2, size * 1.18, "=", size * 0.8, Drawing.color("white"), (local * 4).clamp(0, 1)) if i.positive?
            svg << drawing.text(middle, size * 0.92, top.to_s, size, tint, (local / 0.35).clamp(0, 1))
            svg << %(<g transform="translate(#{left.round(1)} #{(size * 1.1).round(1)})">#{Drawing.stroke(bar, tint, size / 16.0, ((local - 0.35) / 0.25).clamp(0, 1))}</g>)
            svg << drawing.text(middle, size * 2.2, bottom.to_s, size, tint, ((local - 0.6) / 0.4).clamp(0, 1))
            left += width + equals
            svg
          end.join
        end
        [ size * 2.4, 0.8 * parts.size, draw ]
      end

      # The 36 outcomes of two dice: the first die's faces across the top (blue), the second's down
      # the side (pink), and every total in its cell.
      def shape_grid(_piece, drawing)
        cell = grid_cell_size
        size = cell * 7
        header = cell * 0.66
        lines = (0..6).flat_map do |i|
          [ drawing.line_points(cell, cell + i * cell, size, cell + i * cell), drawing.line_points(cell + i * cell, cell, cell + i * cell, size) ]
        end
        tops = (1..6).map { |face| drawing.rounded_square_points(0, 0, header, header * 0.16) }
        sides = (1..6).map { |face| drawing.rounded_square_points(0, 0, header, header * 0.16) }
        grey, dim = Drawing.color("grey"), Drawing.color("dim")
        draw = lambda do |p, x|
          left = x - size / 2
          svg = +%(<g transform="translate(#{left.round(1)} 0)">)
          (1..6).each do |face|
            local = ((p / 0.25) * 6 - (face - 1)).clamp(0, 1)
            offset = cell * face + (cell - header) / 2
            svg << %(<g transform="translate(#{offset.round(1)} #{((cell - header) / 2).round(1)})">#{drawing.die(0, 0, header, face, Drawing.color("blue"), local, tops[face - 1])}</g>)
            svg << %(<g transform="translate(#{((cell - header) / 2).round(1)} #{offset.round(1)})">#{drawing.die(0, 0, header, face, Drawing.color("pink"), local, sides[face - 1])}</g>)
          end
          lines.each_with_index { |line, i| svg << Drawing.stroke(line, grey, 3.5, ((p - 0.25) / 0.2 * 14 - i).clamp(0, 1)) }
          (1..6).each do |row|
            (1..6).each do |column|
              local = (p - 0.45) / 0.5 * 6.1 - (row - 1) - (column - 1) * 0.12 >= 0.5 ? 1 : 0
              svg << drawing.text(cell * column + cell / 2, cell * row + cell * 0.68, (row + column).to_s, cell * 0.5, dim, local)
            end
          end
          svg << "</g>"
        end
        [ size, 3.0, draw ]
      end

      # From "from" to "to" (0 to 1 when not given), with a tick at every whole number when there are
      # few enough, and the marks in yellow above it.
      def shape_number_line(piece, drawing)
        width = column_width * 0.9
        from, to = piece["from"] || 0.0, piece["to"] || 1.0
        at = ->(value) { width * (value - from) / (to - from) }
        axis = drawing.line_points(0, 70, width, 70, 20)
        whole = (from.ceil..to.floor).to_a
        whole = [ from, to ] if whole.size > 21 || whole.size < 2
        ticks = whole.map { |value| [ value, drawing.line_points(at.call(value), 52, at.call(value), 88, 4) ] }
        marks = piece["marks"].map { |mark| [ mark, drawing.line_points(at.call(mark["value"]), 40, at.call(mark["value"]), 100, 4) ] }
        white, yellow = Drawing.color("white"), Drawing.color("yellow")
        labelled = ticks.size <= 11 ? ticks : [ ticks.first, ticks.last ]
        draw = lambda do |p, x|
          left = x - width / 2
          svg = +%(<g transform="translate(#{left.round(1)} 0)">)
          svg << Drawing.stroke(axis, white, 5, (p / 0.4).clamp(0, 1))
          shown = ((p - 0.3) / 0.15).clamp(0, 1)
          ticks.each { |_, tick| svg << Drawing.stroke(tick, white, 4, shown) }
          labelled.each { |value, _| svg << drawing.text(at.call(value), 150, number_text(value), 48, white, shown) }
          marks.each_with_index do |(mark, tick), i|
            local = ((p - 0.45) / 0.55 * marks.size - i).clamp(0, 1)
            svg << Drawing.stroke(tick, yellow, 7, local)
            svg << drawing.text(at.call(mark["value"]), 25, mark["label"], 50, yellow, local) if mark["label"].present?
          end
          svg << "</g>"
        end
        [ 180, 0.8 + 0.3 * marks.size, draw ]
      end

      # A triangle, right triangle, rectangle, square or circle, outlined first, then its labels.
      def shape_shape(piece, drawing)
        size = [ column_width * 0.6, area_height * 0.36, 520 ].min
        kind, sides, angles = piece["shape"], piece["sides"], piece["angles"]
        white, blue, yellow = Drawing.color("white"), Drawing.color("blue"), Drawing.color("yellow")
        corners, labels, marks = shape_geometry(kind, size, drawing)
        outline = corners ? (corners + [ corners.first ]).each_cons(2).map { |(x1, y1), (x2, y2)| drawing.line_points(x1, y1, x2, y2) } : []
        ring = drawing.ring_points(0, size / 2.0, size / 2.0, size / 2.0, overshoot: 0.02) if kind == "circle"
        center = corners ? [ corners.sum(&:first) / corners.size, corners.sum(&:last) / corners.size ] : [ 0, size / 2.0 ]
        draw = lambda do |p, x|
          line = (p / 0.6).clamp(0, 1)
          svg = +%(<g transform="translate(#{x.round(1)} 40)">)
          if ring
            svg << Drawing.stroke(ring, white, 6, line)
            svg << Drawing.stroke(drawing_radius(size), blue, 5, ((p - 0.5) / 0.2).clamp(0, 1))
          else
            outline.each_with_index { |edge, i| svg << Drawing.stroke(edge, white, 6, (line * outline.size - i).clamp(0, 1)) }
            marks.each { |mark| svg << Drawing.stroke(mark, white, 4, ((p - 0.55) / 0.1).clamp(0, 1)) }
          end
          shown = ((p - 0.65) / 0.35).clamp(0, 1)
          sides.each_with_index do |text, i|
            next if text.blank? || labels[i].nil?

            lx, ly = labels[i]
            svg << drawing.text(lx, ly + 20, text, 64, blue, shown)
          end
          angles.each_with_index do |text, i|
            next if text.blank? || corners.nil? || corners[i].nil?

            cx, cy = corners[i]
            dx, dy = center[0] - cx, center[1] - cy
            reach = 85 / Math.hypot(dx, dy).clamp(1, Float::INFINITY)
            svg << drawing.text(cx + dx * reach, cy + dy * reach + 18, text, 50, yellow, shown)
          end
          svg << "</g>"
        end
        [ size + 120, 1.6, draw ]
      end

      # [corners (nil for a circle), where each side's label goes, extra marks (a right angle's square)],
      # all around x = 0 with the top at 0.
      def shape_geometry(kind, size, drawing)
        half = size / 2.0
        case kind
        when "right_triangle"
          a, b, c = [ -half, 0 ], [ -half, size ], [ half, size ]
          box = 36
          square = [ drawing.line_points(-half, size - box, -half + box, size - box, 3), drawing.line_points(-half + box, size - box, -half + box, size, 3) ]
          # legs: the upright one (left) and the base, then the hypotenuse
          [ [ b, c, a ], [ [ -half - 60, half ], [ 0, size + 55 ], [ 45, half - 45 ] ], square ]
        when "triangle"
          a, b, c = [ -half, size ], [ half, size ], [ -half * 0.2, 0 ]
          # base, right side, left side
          [ [ a, b, c ], [ [ 0, size + 55 ], [ half * 0.55, half - 20 ], [ -half * 0.85, half - 20 ] ], [] ]
        when "rectangle"
          top = size * 0.2
          corners = [ [ -half, top ], [ half, top ], [ half, size ], [ -half, size ] ]
          [ corners, [ [ 0, size + 55 ], [ half + 70, (top + size) / 2 ] ], [] ]
        when "square"
          corners = [ [ -half, 0 ], [ half, 0 ], [ half, size ], [ -half, size ] ]
          [ corners, [ [ 0, size + 55 ] ], [] ]
        else
          [ nil, [ [ half / 2, half - 25 ] ], [] ]
        end
      end

      def drawing_radius(size)
        Drawing.new(size.round).line_points(0, size / 2.0, size / 2.0, size / 2.0, 6)
      end

      # Axes with a light grid, then each curve y = a·x² + b·x + c drawn left to right, then the points.
      def shape_graph(piece, drawing)
        box = [ column_width * 0.85, area_height * 0.75, 760 ].min
        x_from, x_to = piece["x"]
        samples = (0..80).map { |i| x_from + (x_to - x_from) * i / 80.0 }
        curves = piece["lines"].map { |line| samples.map { |value| [ value, line["a"] * value**2 + line["b"] * value + line["c"] ] } }
        y_from, y_to = piece["y"] || fitted_range(curves.flatten(1).map(&:last) + piece["points"].map { |point| point["y"] })
        px = ->(value) { (value - x_from) / (x_to - x_from) * box - box / 2 }
        py = ->(value) { box - (value - y_from) / (y_to - y_from) * box }
        @graph_axes = [ px, py, [ x_from, x_to ], [ y_from, y_to ] ]
        axis_x = py.call(0.0.clamp(y_from, y_to))
        axis_y = px.call(0.0.clamp(x_from, x_to))
        x_ticks, y_ticks = ticks(x_from, x_to), ticks(y_from, y_to)
        axes = [ drawing.line_points(-box / 2, axis_x, box / 2, axis_x, 16), drawing.line_points(axis_y, box, axis_y, 0, 16) ]
        paths = curves.map { |points| points.map { |value, y| [ px.call(value), py.call(y) ] } }
        colors = %w[yellow green pink].map { |name| Drawing.color(name) }
        grey, white, dim = Drawing.color("grey"), Drawing.color("white"), Drawing.color("dim")
        clip = "g#{object_id}"
        draw = lambda do |p, x|
          svg = +%(<g transform="translate(#{x.round(1)} 20)">)
          svg << %(<clipPath id="#{clip}"><rect x="#{(-box / 2).round(1)}" y="0" width="#{box.round(1)}" height="#{box.round(1)}"/></clipPath>)
          grid = (p / 0.15).clamp(0, 1)
          x_ticks.each { |value| svg << %(<line x1="#{px.call(value).round(1)}" y1="0" x2="#{px.call(value).round(1)}" y2="#{box.round(1)}" stroke="#{grey}" stroke-width="1.5" opacity="#{(grid * 0.6).round(2)}"/>) }
          y_ticks.each { |value| svg << %(<line x1="#{(-box / 2).round(1)}" y1="#{py.call(value).round(1)}" x2="#{(box / 2).round(1)}" y2="#{py.call(value).round(1)}" stroke="#{grey}" stroke-width="1.5" opacity="#{(grid * 0.6).round(2)}"/>) }
          axes.each { |axis| svg << Drawing.stroke(axis, white, 5, (p / 0.3).clamp(0, 1)) }
          numbers = ((p - 0.2) / 0.15).clamp(0, 1)
          tick_labels(x_ticks).each { |value| svg << drawing.text(px.call(value), axis_x + 42, number_text(value), 34, dim, numbers) }
          tick_labels(y_ticks).each { |value| svg << drawing.text(axis_y - 30, py.call(value) + 12, number_text(value), 34, dim, numbers) }
          paths.each_with_index do |path, i|
            local = ((p - 0.35) / 0.45 * paths.size - i).clamp(0, 1)
            svg << %(<g clip-path="url(##{clip})">#{Drawing.stroke(path, colors[i % 3], 7, local)}</g>)
            label = piece["lines"][i]["label"]
            next if label.blank? || local < 1

            lx, ly = path[(path.size * (0.85 - 0.3 * i)).round.clamp(0, path.size - 1)]
            svg << drawing.text(lx.clamp(-box / 2 + 80, box / 2 - 80), ly.clamp(40, box - 10) - 25, label, 48, colors[i % 3], 1.0)
          end
          piece["points"].each_with_index do |point, i|
            local = ((p - 0.8) / 0.2 * piece["points"].size - i).clamp(0, 1)
            next if local <= 0

            cx, cy = px.call(point["x"]), py.call(point["y"])
            svg << %(<circle cx="#{cx.round(1)}" cy="#{cy.round(1)}" r="#{(11 * local).round(1)}" fill="#{Drawing.color("pink")}"/>)
            svg << drawing.text(cx + 20, cy - 22, point["label"], 44, Drawing.color("pink"), local, anchor: "start") if point["label"].present?
          end
          svg << "</g>"
        end
        [ box + 70, 1.4 + 0.6 * paths.size, draw ]
      end

      # A y range that shows every value, with a margin, and always 0.
      def fitted_range(values)
        values = values.select { |value| value.finite? }.map { |value| value.clamp(-Plan::MAX_RANGE, Plan::MAX_RANGE) } + [ 0.0 ]
        low, high = values.minmax
        high = low + 1 if high == low
        margin = (high - low) * 0.1
        [ low - margin, high + margin ]
      end

      # Grid lines at a round step, about 5 to 10 of them.
      def ticks(from, to)
        span = to - from
        step = [ 1, 2, 5 ].product([ 0.1, 1, 10, 100 ]).map { |a, b| a * b }.sort.find { |candidate| span / candidate <= 10 } || 1000
        ((from / step).ceil..(to / step).floor).map { |i| (i * step).round(6) }
      end

      # Every other label when the ticks are crowded, and none at 0 (the axes cross there).
      def tick_labels(values)
        labelled = values.size > 6 ? values.each_slice(2).map(&:first) : values
        labelled.reject(&:zero?)
      end

      def number_text(value)
        value == value.round ? value.round.to_s : value.round(2).to_s
      end

      # Bars growing from a baseline, each with its value above and its label below.
      def shape_bars(piece, drawing)
        bars = piece["bars"]
        height = [ area_height * 0.4, 460 ].min
        width = column_width * 0.9
        slot = width / bars.size
        top = bars.map { |bar| bar["value"] }.max
        base = drawing.line_points(-width / 2, height, width / 2, height, 16)
        colors = %w[blue pink green yellow white blue].map { |name| Drawing.color(name) }
        draw = lambda do |p, x|
          svg = +%(<g transform="translate(#{x.round(1)} 60)">)
          svg << Drawing.stroke(base, Drawing.color("white"), 5, (p / 0.2).clamp(0, 1))
          bars.each_with_index do |bar, i|
            local = ((p - 0.15) / 0.85 * bars.size - i).clamp(0, 1)
            bar_height = height * bar["value"] / top * [ local / 0.7, 1 ].min
            left = -width / 2 + slot * i + slot * 0.18
            middle = left + slot * 0.32
            svg << %(<rect x="#{left.round(1)}" y="#{(height - bar_height).round(1)}" width="#{(slot * 0.64).round(1)}" height="#{bar_height.round(1)}" ) +
                   %(fill="#{colors[i]}" fill-opacity="0.35" stroke="#{colors[i]}" stroke-width="5"/>)
            shown = ((local - 0.7) / 0.3).clamp(0, 1)
            svg << drawing.text(middle, height - height * bar["value"] / top - 18, number_text(bar["value"]), 50, colors[i], shown)
            svg << drawing.text(middle, height + 60, bar["label"], 46, Drawing.color("white"), shown) if bar["label"].present?
          end
          svg << "</g>"
        end
        [ height + 140, 0.6 + 0.5 * bars.size, draw ]
      end

      # A circle cut into equal slices, the shaded ones filled in one by one.
      def shape_pie(piece, drawing)
        radius = [ column_width * 0.28, area_height * 0.2, 220 ].min
        parts, shaded = piece["parts"], piece["shaded"]
        ring = drawing.ring_points(0, radius, radius, radius, overshoot: 0.03)
        angle = ->(i) { -Math::PI / 2 + i * 2 * Math::PI / parts }
        cuts = (0...parts).map { |i| drawing.line_points(0, radius, radius * Math.cos(angle.call(i)), radius + radius * Math.sin(angle.call(i)), 4) }
        green = Drawing.color("green")
        draw = lambda do |p, x|
          svg = +%(<g transform="translate(#{x.round(1)} 10)">)
          (0...shaded).each do |i|
            local = ((p - 0.5) / 0.5 * shaded - i).clamp(0, 1)
            next if local <= 0

            from, to = angle.call(i), angle.call(i + 1)
            svg << %(<path d="M0 #{radius} L#{(radius * Math.cos(from)).round(1)} #{(radius + radius * Math.sin(from)).round(1)} ) +
                   %(A#{radius} #{radius} 0 0 1 #{(radius * Math.cos(to)).round(1)} #{(radius + radius * Math.sin(to)).round(1)} Z" ) +
                   %(fill="#{green}" fill-opacity="#{(0.55 * local).round(2)}"/>)
          end
          svg << Drawing.stroke(ring, Drawing.color("white"), 6, (p / 0.3).clamp(0, 1))
          cuts.each_with_index { |cut, i| svg << Drawing.stroke(cut, Drawing.color("white"), 4, ((p - 0.25) / 0.25 * parts - i).clamp(0, 1)) }
          svg << "</g>"
        end
        [ radius * 2 + 40, 1.2 + 0.25 * shaded, draw ]
      end

      # Rows of dots, row by row: 3 rows of 4 is 3 × 4.
      def shape_dots(piece, drawing)
        rows, columns = piece["rows"], piece["columns"]
        gap = [ column_width * 0.85 / columns, area_height * 0.45 / rows, 90 ].min
        color = Drawing.color("yellow")
        draw = lambda do |p, x|
          left = x - gap * (columns - 1) / 2.0
          svg = +""
          rows.times do |row|
            local = (p * rows - row).clamp(0, 1)
            columns.times do |column|
              grow = (local * columns - column).clamp(0, 1)
              next if grow <= 0

              svg << %(<circle cx="#{(left + column * gap).round(1)}" cy="#{(gap / 2 + row * gap).round(1)}" r="#{(gap * 0.3 * grow).round(1)}" fill="#{color}"/>)
            end
          end
          svg
        end
        [ gap * rows, 0.3 * rows + 0.3, draw ]
      end

      # The grid's cell for a pair of faces: [center x, center y, cell size] on the page.
      def grid_cells(center_x, top, _piece)
        cell = grid_cell_size
        left = center_x - cell * 3.5
        ->(first, second) { [ left + cell * first + cell / 2.0, top + cell * second + cell / 2.0, cell ] }
      end

      # Small enough to leave room under it for the working on a Short.
      def grid_cell_size
        [ column_width, area_height * 0.7 ].min / 7.0
      end

      # A writing size that fits the column.
      def fit(size, characters)
        [ size, column_width / (characters * Drawing::CHAR_WIDTH * 1.05) ].min
      end
  end
end
