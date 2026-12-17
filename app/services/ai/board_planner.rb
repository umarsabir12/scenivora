module Ai
  # Plans a teaching-board video (Project#board?), for any maths lesson (chance, arithmetic, fractions,
  # geometry, graphs): for each scene, what the teacher draws on the board
  # while the narration says it, from a fixed set of pieces that Board::Layout knows how to draw. One
  # call for the whole video, on the script's model, since the board must follow the lesson step by
  # step. The answer is checked in code (Board::Plan): wrong sums and impossible dice are dropped.
  class BoardPlanner
    Result = Data.define(:scenes, :total_tokens, :cost_usd)

    SYSTEM_PROMPT = <<~PROMPT.freeze
      You plan the blackboard of a maths lesson video in the style of Khan Academy: while the teacher
      speaks, the board shows exactly what they are saying, written and drawn step by step, so the
      viewer sees the reasoning build up. Input: the narration split into numbered beats.

      Return a JSON object: {"beats": [{"beat": <number>, "page": "new" | "same", "pieces": [<piece>, ...]}, ...]}
      with one entry per beat, in order.

      Pieces (every piece has "cue": 1-4 words copied exactly from that beat's narration, said as the
      piece should appear):
      - {"type": "write", "text": "<at most 24 characters>", "big": true|false, "color": "white|yellow|blue|pink|green"}
        A short equation, number or label, written as a maths teacher would: "6 × 6 = 36", "P(7) = ?",
        "favourable ÷ all". Use digits and symbols (×, ÷, =, +, −), never a sentence. "big" for the one
        key result or question of a beat ("Why?", "1/6").
      - {"type": "dice", "faces": [1-6, ...], "total": true|false} One to four dice showing those faces;
        "total" writes "= <sum>" after them.
      - {"type": "coins", "sides": ["H"|"T", ...]} One to six coins, heads or tails.
      - {"type": "fraction", "top": <whole number>, "bottom": <whole number>, "simplify": true|false}
        "simplify" adds "= <simplest form>".
      - {"type": "grid"} The 6 × 6 table of every outcome of two dice: the first die across the top, the
        second down the side, each cell showing the total.
      - {"type": "circle", "cell": [<first die>, <second die>]} Rings one cell of the grid already on
        the board. Use one circle per outcome the narration names, each cued on its own words.
      - {"type": "number_line", "from": <number>, "to": <number>, "marks": [{"value": "<number, or a fraction like 1/6>", "label": "<at most 8 characters>"}]}
        A number line with up to 5 marks. Without "from" and "to" it runs from 0 (impossible) to 1 (certain).
      - {"type": "shape", "shape": "triangle" | "right_triangle" | "rectangle" | "square" | "circle",
         "sides": ["<label>", ...], "angles": ["<label>", ...]}
        Labels of at most 8 characters ("5", "x", "8 cm", "r = 3"). sides: a triangle's base, right side,
        left side; a right triangle's two legs, then its hypotenuse; a rectangle's width and height; a
        square's side; a circle's radius. angles (triangles only): bottom left, bottom right, top.
      - {"type": "graph", "x": [<from>, <to>], "y": [<from>, <to>], "lines": [{"a": <number>, "b": <number>, "c": <number>, "label": "<at most 8 characters>"}],
         "points": [{"x": <number>, "y": <number>, "label": "<at most 8 characters>"}]}
        Axes with up to 3 curves y = a·x² + b·x + c (a straight line has a = 0) and up to 6 points. "y"
        may be left out. Give it room for the points the lesson will add later.
      - {"type": "point", "x": <number>, "y": <number>, "label": "<at most 10 characters>"} Plots one more
        point on the graph already on the board, as the narration reaches it ("(1, 3)").
      - {"type": "bars", "bars": [{"label": "<at most 8 characters>", "value": <number>}, ...]} A bar chart of 2 to 6 bars.
      - {"type": "pie", "parts": <2-12>, "shaded": <number of parts>} A circle cut into equal parts,
        some shaded: a fraction you can see.
      - {"type": "dots", "rows": <1-10>, "columns": <1-12>} Rows of dots, for multiplying and counting.

      Rules:
      - Show what the narration says, nothing else, and every number exactly as the narration says it.
        Never invent an example, a number or a step the narration doesn't have: dice show only faces the
        narration names, a graph only the curve it describes.
      - Never answer a question the narration leaves open (a question for the viewer, a "pause and try
        it"): write the question ("P(10) = ?"), not anything that gives the answer away.
      - Each piece adds something new. Don't write again what is already on the board: a fraction once,
        then "= 1/6" by simplifying it, not the same fraction three times.
      - Write correct maths notation only: "P(7) = 6 × P(12)", never shorthand like "7: 6 × 12". A sum
        with "=" must be true.
      - Two or three pieces for most beats, up to six for a beat that counts things out. A beat may have
        none when it only repeats what is already on the board.
      - "page": "new" starts a clean board (the camera scrolls to it); "same" keeps writing on the board
        as it is. Use "same" while the lesson works on one thing (the grid, then circling its cells),
        and "new" when it moves to a new idea. The first beat is "new".
      - Build on the drawing that is up instead of starting again: circle the grid's cells, plot points on
        the graph, label the shape's sides ("leg", "hypotenuse", "3") rather than writing those words
        on their own. Keep one drawing on the board ("same") for as long as the lesson works on it.
      - A circle needs a grid, and a point a graph, on the same page: the drawing's beat or a "same" beat
        right after it.
      - Prefer drawing to words: a word or label on its own is only for a new term the narration
        defines, and never a filler like "test" or "3 sides".
      - A page holds about four pieces on a short video: a grid, graph or shape fills half of it. Start a
        "new" page rather than squeezing.
      - Cues: copy the words exactly, in the order they are spoken, and give each piece the words that
        name it ("one and six" for the die pair 1 and 6, "thirty-six" for 36).
      - Colours: yellow for results and questions, green for what is being counted, blue and pink to
        tell two things apart; white otherwise.
      - Return only the JSON object.
    PROMPT

    def self.model
      ENV["OPENAI_BOARD_MODEL"].presence || ENV["OPENAI_SCRIPT_MODEL"].presence ||
        ENV.fetch("OPENAI_DIRECTOR_MODEL", Ai::ResearchGenerator::DEFAULT_MODEL)
    end

    def initialize(generator: Ai::ResearchGenerator.new(model: self.class.model))
      @generator = generator
    end

    # scenes: records with position and text. Returns Result with scenes as { position => Board::Plan::Scene }.
    def call(topic:, scenes:)
      beats = scenes.map { |scene| "Beat #{scene.position}: #{scene.text}" }
      input = "Topic: #{topic}\n\n#{beats.join("\n")}\n\nThere are #{scenes.size} beats: return #{scenes.size} entries."
      result = @generator.call(instructions: SYSTEM_PROMPT, input: input, effort: "low")
      data = parse(result.text)
      entries = Array(data["beats"]).select { |entry| entry.is_a?(Hash) }.index_by { |entry| entry["beat"].to_i }
      planned = scenes.to_h { |scene| [ scene.position, Board::Plan.scene(entries[scene.position] || { "page" => "same" }) ] }
      Result.new(scenes: planned, total_tokens: result.total_tokens.to_i, cost_usd: result.cost_usd.to_d)
    end

    private
      def parse(text)
        json = text.to_s[/\{.*\}/m] or raise Ai::Error, "The board planner returned no JSON"
        data = JSON.parse(json)
        data.is_a?(Hash) ? data : {}
      rescue JSON::ParserError
        raise Ai::Error, "The board planner returned invalid JSON"
      end
  end
end
