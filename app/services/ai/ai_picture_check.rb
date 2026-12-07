module Ai
  # Looks at a finished AI picture (a small preview) and says whether it can go in the video: the
  # right era and side, nothing modern, no writing, nothing graphic. Nothing looked at AI pictures
  # before: project 42 got a modern assault rifle, American helmets, a masked man and a book of
  # gibberish straight into its video. One cheap vision call per picture (about $0.0015 at high detail).
  class AiPictureCheck
    Result = Data.define(:ok, :problem, :total_tokens, :cost_usd)

    # Hard problems only. It once also judged relevance: project 46's stick figures failed for not
    # showing "a cervical X-ray", and its 1.00 USD opening clip was thrown away for the same reason; and
    # with no period it failed project 45's modern exercise photos for "not matching historical context".
    SYSTEM_PROMPT = <<~PROMPT.freeze
      You check one AI-made picture for a scene of a video, given the scene's narration and, for a
      story set in the past, its period. Reject it only when it shows:
      - when a period is given: anything from a later era (modern weapons, gear, clothing, vehicles
        or buildings) or the wrong side (another country's uniforms, insignia or helmets). Look at
        every gun: a curved magazine, a pistol grip or a rail on a rifle means a modern assault rifle.
        With no period the story is set today, and modern people, clothes and places are right; but
        when the narration names a past year or era for this scene, things of that time are right too;
      - writing of any kind: letters, scribbles, signs, labels, pages of text, a map with names;
      - wounds, blood, bodies or graphic violence;
      - badly malformed people (extra limbs, melted faces) or a picture with no clear subject.
      Never reject a picture for being a loose, symbolic or simple fit to the narration, or for being a
      plain drawing in its style. Real, named people may be shown, faces included: never reject a
      picture for showing a real or famous person, and do not judge whether they look like themselves.
      Do not reject for small details.

      Return only JSON:
      {"ok": true | false,
       "problem": "<if not ok: what is wrong, in a short phrase an image model can avoid, else empty>"}
    PROMPT

    def initialize(generator: Ai::TextGenerator.new)
      @generator = generator
    end

    # jpeg: the picture's preview. period: Project#period_look, if written. look: the picture's look
    # (Ai::ImageGenerator::LOOKS key or "custom"); told a drawn look, it stops failing whiteboard
    # sketches for "a plain drawing that lacks detail and realism" (project 51).
    def call(jpeg:, narration:, period: nil, look: nil)
      prompt = "Narration: #{narration}"
      prompt += period.present? ? "\nPeriod: #{period}" : "\nPeriod: none, the story is set today."
      if look.present? && !ImageGenerator::PHOTO_LOOKS.include?(look)
        name = ImageGenerator::LOOKS.fetch(look, "the video's own style")
        prompt += "\nLook: #{name}, a drawing. Simple lines, flat colour and little detail or realism are its style, never a problem."
        # Half of project 51's whiteboard pictures were photos of a board on a wall.
        prompt += " Reject a photo of a physical whiteboard (its frame, tray, the wall or room)." if look == "whiteboard"
      end
      # High detail: at low detail it passed two of six pictures with the same AK-style rifles it
      # failed in the other four (project 43).
      result = @generator.call(system_prompt: SYSTEM_PROMPT, user_prompt: prompt, temperature: 0, json: true, images: [ jpeg ],
                               detail: "high")
      data = JSON.parse(result.text)
      raise Ai::Error, "The AI picture check returned no answer" unless data.is_a?(Hash) && [ true, false ].include?(data["ok"])

      Result.new(ok: data["ok"], problem: data["ok"] ? "" : data["problem"].to_s.squish.first(200),
                 total_tokens: result.total_tokens, cost_usd: result.cost_usd)
    rescue JSON::ParserError
      raise Ai::Error, "The AI picture check returned invalid JSON"
    end
  end
end
