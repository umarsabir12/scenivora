module Board
  # What a teaching-board video draws, scene by scene: the pieces the board planner asked for, kept
  # only when they make sense. The maths shown is worked out here, not taken from the model: a dice
  # total is added up, a fraction is simplified, and a written sum like "6 × 6 = 36" is checked and
  # dropped when it's wrong. Stored per scene as plan["board"] ({ "page" => ..., "pieces" => [...] }).
  #
  # A piece is drawn when the narration reaches its cue (a few words copied from the scene's narration,
  # Board::Cues); one without a cue that matches is drawn in its turn, spread through the scene.
  class Plan
    TYPES = %w[write dice coins fraction grid circle number_line shape graph point bars pie dots].freeze
    SHAPES = %w[triangle right_triangle rectangle square circle].freeze
    # How many side labels each shape takes: a triangle's base, right side and left side; a right
    # triangle's two legs, then its hypotenuse; a rectangle's width and height; a circle's radius.
    SHAPE_SIDES = { "triangle" => 3, "right_triangle" => 3, "rectangle" => 2, "square" => 1, "circle" => 1 }.freeze
    MAX_LABEL = 10
    MAX_CURVES = 3
    MAX_POINTS = 6
    MAX_BARS = 6
    MAX_RANGE = 1_000
    COLORS = %w[white yellow blue pink green].freeze
    PAGES = %w[new same].freeze
    MAX_PIECES = 8
    MAX_TEXT = 28
    MAX_CUE = 60
    MAX_DICE = 4
    MAX_COINS = 6
    MAX_MARKS = 5
    MAX_NUMBER = 9_999

    Piece = Data.define(:type, :cue, :data) do
      def [](key) = data[key.to_s]

      def to_h = { "type" => type, "cue" => cue, **data }
    end
    Scene = Data.define(:page, :pieces) do
      def to_h = { "page" => page, "pieces" => pieces.map(&:to_h) }
    end

    # Arithmetic only: digits, the four operations, brackets and "=".
    ARITHMETIC = %r{\A[\d\s.+\-−×*÷/()=²³]+\z}
    # "6 x 6" is a times sign; any other x ("x = 2") is a letter, so the writing isn't a sum to check.
    TIMES_X = /(?<=\d)\s*x\s*(?=\d)/

    # entry: one beat of the planner's answer, or a stored plan["board"].
    def self.scene(entry)
      entry = entry.to_h
      pieces = Array(entry["pieces"]).filter_map { |raw| piece(raw) }.first(MAX_PIECES)
      Scene.new(page: entry["page"].to_s.presence_in(PAGES) || "new", pieces: pieces)
    end

    def self.piece(raw)
      return unless raw.is_a?(Hash)

      type = raw["type"].to_s.presence_in(TYPES) or return
      data = send("#{type}_data", raw) or return
      color = raw["color"].to_s.presence_in(COLORS)
      data = data.merge("color" => color) if color && %w[write fraction dice coins].include?(type)
      Piece.new(type: type, cue: raw["cue"].to_s.squish.first(MAX_CUE), data: data)
    end

    def self.write_data(raw)
      text = raw["text"].to_s.squish
      return if text.empty? || text.length > MAX_TEXT
      sum = text.gsub(TIMES_X, " × ")
      return if sum.match?(ARITHMETIC) && sum.include?("=") && !true_sum?(sum)

      { "text" => text, "big" => raw["big"] == true }
    end

    def self.dice_data(raw)
      faces = Array(raw["faces"]).map { |face| Integer(face, exception: false) }
      return if faces.empty? || faces.size > MAX_DICE || faces.any? { |face| face.nil? || !face.between?(1, 6) }

      { "faces" => faces, "total" => raw["total"] == true && faces.size > 1 }
    end

    def self.coins_data(raw)
      sides = Array(raw["sides"]).map { |side| side.to_s.strip.upcase[0] }
      return if sides.empty? || sides.size > MAX_COINS || sides.any? { |side| !%w[H T].include?(side) }

      { "sides" => sides }
    end

    def self.fraction_data(raw)
      top, bottom = Integer(raw["top"], exception: false), Integer(raw["bottom"], exception: false)
      return unless top && bottom && top.between?(0, MAX_NUMBER) && bottom.between?(1, MAX_NUMBER)

      simple = Rational(top, bottom)
      reduced = raw["simplify"] == true && simple.denominator != bottom && top.positive?
      { "top" => top, "bottom" => bottom, "simplified" => (reduced ? [ simple.numerator, simple.denominator ] : nil) }.compact
    end

    # The sums of two dice, first die across, second down.
    def self.grid_data(_raw)
      {}
    end

    def self.circle_data(raw)
      cell = Array(raw["cell"]).map { |value| Integer(value, exception: false) }
      return unless cell.size == 2 && cell.all? { |value| value&.between?(1, 6) }

      { "cell" => cell }
    end

    # A line from "from" to "to" (0 to 1 unless given) with marks on it.
    def self.number_line_data(raw)
      from = raw.key?("from") ? number(raw["from"]) : 0
      to = raw.key?("to") ? number(raw["to"]) : 1
      return unless from && to && to > from && from >= -MAX_RANGE && to <= MAX_RANGE

      marks = Array(raw["marks"]).filter_map do |mark|
        next unless mark.is_a?(Hash)

        value = number(mark["value"])
        next unless value&.between?(from, to)

        { "value" => value.to_f.round(4), "label" => label(mark["label"]) }
      end.first(MAX_MARKS)
      { "from" => from.to_f, "to" => to.to_f, "marks" => marks } if marks.any? || raw.key?("from")
    end

    # A shape with its sides (and a triangle's angles) labelled. Numbers are checked where they can
    # be: a right triangle's sides must fit Pythagoras, a triangle's angles must add up to 180°.
    def self.shape_data(raw)
      kind = raw["shape"].to_s.presence_in(SHAPES) or return
      sides = Array(raw["sides"]).map { |side| label(side) }.first(SHAPE_SIDES.fetch(kind))
      angles = kind.include?("triangle") ? Array(raw["angles"]).map { |angle| label(angle) }.first(3) : []
      return unless pythagorean?(kind, sides) && angles_add_up?(angles)

      { "shape" => kind, "sides" => sides, "angles" => angles }
    end

    # y = a·x² + b·x + c for each curve, on axes from x[0] to x[1] (and y, else fitted to the curves),
    # with labelled points.
    def self.graph_data(raw)
      x_range = range(raw["x"]) || [ -5.0, 5.0 ]
      curves = Array(raw["lines"]).filter_map do |line|
        next unless line.is_a?(Hash)

        a, b, c = %w[a b c].map { |key| line.key?(key) ? number(line[key]) : 0 }
        { "a" => a.to_f, "b" => b.to_f, "c" => c.to_f, "label" => label(line["label"]) } if a && b && c
      end.first(MAX_CURVES)
      points = Array(raw["points"]).filter_map do |point|
        next unless point.is_a?(Hash)

        x, y = number(point["x"]), number(point["y"])
        { "x" => x.to_f, "y" => y.to_f, "label" => label(point["label"]) } if x && y && x.between?(*x_range)
      end.first(MAX_POINTS)
      return if curves.empty? && points.empty?

      { "x" => x_range, "y" => range(raw["y"]), "lines" => curves, "points" => points }.compact
    end

    # A point plotted on the graph already on the board (Board::Layout), with its label.
    def self.point_data(raw)
      x, y = number(raw["x"]), number(raw["y"])
      { "x" => x.to_f, "y" => y.to_f, "label" => label(raw["label"]) } if x && y && x.abs <= MAX_RANGE && y.abs <= MAX_RANGE
    end

    def self.bars_data(raw)
      bars = Array(raw["bars"]).filter_map do |bar|
        next unless bar.is_a?(Hash)

        value = number(bar["value"])
        { "label" => label(bar["label"]), "value" => value.to_f } if value && value >= 0 && value <= MAX_NUMBER * 100
      end.first(MAX_BARS)
      { "bars" => bars } if bars.size >= 2 && bars.any? { |bar| bar["value"].positive? }
    end

    # A circle cut into equal parts, some shaded: a fraction you can see.
    def self.pie_data(raw)
      parts, shaded = Integer(raw["parts"], exception: false), Integer(raw["shaded"], exception: false)
      return unless parts&.between?(2, 12) && shaded&.between?(0, parts)

      { "parts" => parts, "shaded" => shaded }
    end

    # Rows of dots: multiplication and counting.
    def self.dots_data(raw)
      rows, columns = Integer(raw["rows"], exception: false), Integer(raw["columns"], exception: false)
      return unless rows&.between?(1, 10) && columns&.between?(1, 12)

      { "rows" => rows, "columns" => columns }
    end

    def self.label(value) = value.to_s.squish.first(MAX_LABEL)

    # [from, to] as numbers, or nil.
    def self.range(value)
      from, to = Array(value).first(2).map { |end_value| number(end_value) }
      [ from.to_f, to.to_f ] if from && to && to > from && from >= -MAX_RANGE && to <= MAX_RANGE
    end

    def self.pythagorean?(kind, sides)
      return true unless kind == "right_triangle" && sides.size == 3

      a, b, c = sides.map { |side| number(side.delete_suffix("cm").delete_suffix("m")) }
      return true unless a && b && c

      (a**2 + b**2 - c**2).abs < 1e-6
    end

    def self.angles_add_up?(angles)
      values = angles.map { |angle| number(angle.delete("°")) }
      values.size < 3 || values.any?(&:nil?) || values.sum == 180
    end

    # "1/6", "-2", "0.5" or 0.5 as a number, or nil.
    def self.number(value)
      text = value.to_s.strip.tr("−", "-")
      return Rational(text) if text.match?(%r{\A-?\d+(?:\.\d+)?(?:/\d+)?\z}) && !text.end_with?("/0")

      nil
    rescue ArgumentError, ZeroDivisionError
      nil
    end

    # Every side of "a = b = c" is the same number.
    def self.true_sum?(text)
      values = text.split("=").map { |side| evaluate(side) }
      values.none?(&:nil?) && values.uniq.size == 1
    end

    # A side of a written sum, worked out with exact fractions; nil when it isn't one.
    def self.evaluate(side)
      expression = side.tr("−×÷", "-*/").gsub(/\s+/, "")
      return if expression.empty? || !expression.match?(%r{\A[\d.+\-*/()²³]+\z}) || expression.include?("**")

      tokens = expression.scan(%r{\d+(?:\.\d+)?|[+\-*/()²³]})
      Arithmetic.new(tokens).value
    end

    # A tiny parser for + - * / and brackets, so a written sum is checked without eval.
    class Arithmetic
      def initialize(tokens)
        @tokens = tokens
      end

      def value
        result = sum
        @tokens.empty? ? result : nil
      rescue ZeroDivisionError, ArgumentError, NoMethodError
        nil
      end

      private
        def sum
          total = product
          while %w[+ -].include?(@tokens.first)
            total = @tokens.shift == "+" ? total + product : total - product
          end
          total
        end

        def product
          total = factor
          while %w[* /].include?(@tokens.first)
            total = @tokens.shift == "*" ? total * factor : total / factor
          end
          total
        end

        # A number or a bracket, squared or cubed when ² or ³ follows it.
        def factor
          token = @tokens.shift
          value = if token == "("
            inner = sum
            raise ArgumentError unless @tokens.shift == ")"

            inner
          elsif token == "-"
            return -factor
          else
            Rational(token)
          end
          value **= { "²" => 2, "³" => 3 }.fetch(@tokens.shift) while %w[² ³].include?(@tokens.first)
          value
        end
    end
  end
end
