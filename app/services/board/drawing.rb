module Board
  # Hand-drawn SVG for the teaching board: lines and rings with a little wobble, drawn in by their
  # dash offset, and writing revealed left to right, so each piece looks drawn rather than typeset.
  # Every method takes the drawing's progress p (0 to 1) and returns SVG.
  class Drawing
    BACKGROUND = "#1b1d1f".freeze
    COLORS = { "white" => "#f2f2ee", "yellow" => "#f5d547", "blue" => "#5bc0eb", "pink" => "#ff7aa2",
               "green" => "#8fd67c", "grey" => "#6b6f73", "dim" => "#c9c9c4" }.freeze
    # Kalam (SIL Open Font License, vendor/fonts), found through Board::Fonts.
    FONT = "Kalam".freeze
    # Kalam Bold's average advance, as a share of its size: for revealing and fitting writing.
    CHAR_WIDTH = 0.52
    PIPS = { 1 => [ [ 0, 0 ] ], 2 => [ [ -1, -1 ], [ 1, 1 ] ], 3 => [ [ -1, -1 ], [ 0, 0 ], [ 1, 1 ] ],
             4 => [ [ -1, -1 ], [ 1, -1 ], [ -1, 1 ], [ 1, 1 ] ], 5 => [ [ -1, -1 ], [ 1, -1 ], [ 0, 0 ], [ -1, 1 ], [ 1, 1 ] ],
             6 => [ [ -1, -1 ], [ 1, -1 ], [ -1, 0 ], [ 1, 0 ], [ -1, 1 ], [ 1, 1 ] ] }.freeze

    def self.color(name) = COLORS.fetch(name.to_s, COLORS["white"])

    def self.text_width(text, size) = text.to_s.length * size * CHAR_WIDTH

    # seed: the same piece wobbles the same way in every frame and every render.
    def initialize(seed)
      @rng = Random.new(seed)
      @clips = 0
    end

    def wobble(amount = 2.5) = (@rng.rand - 0.5) * 2 * amount

    def line_points(x1, y1, x2, y2, steps = 12)
      bend_x, bend_y = wobble, wobble
      (0..steps).map do |i|
        f = i.to_f / steps
        [ x1 + (x2 - x1) * f + bend_x * Math.sin(f * Math::PI), y1 + (y2 - y1) * f + bend_y * Math.sin(f * Math::PI) ]
      end
    end

    # A ring that overshoots its start a little and grows as it goes round, like one drawn by hand.
    def ring_points(cx, cy, rx, ry, overshoot: 0.12)
      start = @rng.rand * Math::PI * 2
      steps = 48
      (0..(steps * (1 + overshoot)).round).map do |i|
        angle = start + i * 2 * Math::PI / steps
        grow = 1 + 0.06 * i / steps
        [ cx + rx * grow * Math.cos(angle), cy + ry * grow * Math.sin(angle) ]
      end
    end

    def rounded_square_points(x, y, size, radius)
      corners = [ [ x + size - radius, y + radius, -90 ], [ x + size - radius, y + size - radius, 0 ],
                  [ x + radius, y + size - radius, 90 ], [ x + radius, y + radius, 180 ] ]
      points = corners.flat_map do |cx, cy, from|
        (0..6).map { |k| angle = (from + k * 15) * Math::PI / 180; [ cx + radius * Math.cos(angle) + wobble(1), cy + radius * Math.sin(angle) + wobble(1) ] }
      end
      points << points.first
    end

    # A stroke along points, drawn up to p of its length.
    def self.stroke(points, color, width, p)
      return "" if p <= 0

      length = points.each_cons(2).sum { |(x1, y1), (x2, y2)| Math.hypot(x2 - x1, y2 - y1) }
      path = "M" + points.map { |x, y| format("%.1f %.1f", x, y) }.join(" L")
      %(<path d="#{path}" fill="none" stroke="#{color}" stroke-width="#{width.round(1)}" stroke-linecap="round" ) +
        %(stroke-linejoin="round" stroke-dasharray="#{length.round(1)}" stroke-dashoffset="#{(length * (1 - p.clamp(0, 1))).round(1)}"/>)
    end

    # Writing revealed from the left up to p of its width. anchor: "start" or "middle".
    def text(x, y, string, size, color, p, anchor: "middle")
      return "" if p <= 0

      width = self.class.text_width(string, size) * 1.15
      left = anchor == "middle" ? x - width / 2 : x
      escaped = ERB::Util.html_escape(string)
      writing = %(<text x="#{x.round(1)}" y="#{y.round(1)}" font-family="#{FONT}" font-weight="bold" font-size="#{size.round(1)}" ) +
                %(fill="#{color}" text-anchor="#{anchor}">#{escaped}</text>)
      return writing if p >= 1

      id = "r#{object_id}x#{@clips += 1}"
      %(<clipPath id="#{id}"><rect x="#{(left - 10).round(1)}" y="#{(y - size * 1.2).round(1)}" width="#{((width + 20) * p).round(1)}" ) +
        %(height="#{(size * 1.6).round(1)}"/></clipPath><g clip-path="url(##{id})">#{writing}</g>)
    end

    # A die: its outline drawn first, then its pips.
    def die(x, y, size, face, color, p, outline)
      svg = self.class.stroke(outline, color, size / 22.0, [ p / 0.7, 1 ].min)
      return svg if p <= 0.7

      grow = (p - 0.7) / 0.3
      PIPS.fetch(face).each do |dx, dy|
        svg << %(<circle cx="#{(x + size / 2.0 + dx * size * 0.27).round(1)}" cy="#{(y + size / 2.0 + dy * size * 0.27).round(1)}" ) +
               %(r="#{(size * 0.075 * grow).round(1)}" fill="#{color}"/>)
      end
      svg
    end
  end
end
