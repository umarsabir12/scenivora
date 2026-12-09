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
    # So it judges the subject only when it is plainly another one. The period is a guide, not a list:
    # project 58's check failed a 1960s shirt for "not 1960s attire" and the starship Enterprise for
    # "not a 1960s setting", while it passed three pictures of Nichelle Nichols as a white woman; now it
    # gets the people's notes (Ai::CastNotes) and whether the scene is inside a film or TV show.
    SYSTEM_PROMPT = <<~PROMPT.freeze
      You check one AI-made picture for a scene of a video. You get the shot it was asked to show, the
      scene's narration, the story's period when it is set in the past, and notes on how the real
      people in it look. Reject it only when it shows:
      - when a period is given: something from a clearly later time (modern weapons, gear, vehicles,
        phones, buildings or today's fashion) or the wrong side (another country's uniforms, insignia
        or helmets). Look at every gun: a curved magazine, a pistol grip or a rail on a rifle means a
        modern assault rifle. The period's clothes are a guide, not a list to tick off: plain clothes,
        no hats or other colours are fine. With no period the story is set today, and modern people,
        clothes and places are right; but when the narration names a past year or era for this
        scene, things of that time are right too. When the scene is inside a film or TV show, its
        costumes, uniforms, sets and spaceships are right, however futuristic;
      - a named person who plainly doesn't fit their note: another sex, a clearly different skin
        colour, or a very different age. Do not judge whether the face looks like them;
      - a main subject that is plainly not the shot's: people posing in a row for a shot of an empty
        hall, a crowd for a close-up of one person;
      - writing of any kind: letters, scribbles, signs, labels, pages of text, a map with names;
      - wounds, blood, bodies or graphic violence;
      - badly malformed people (extra limbs, melted faces) or a picture with no clear subject.
      Never reject a picture that shows the shot's subject for being a loose, symbolic or simple fit to
      the narration, or for being a plain drawing in its style. Real, named people may be shown, faces
      included: never reject a picture for showing a real or famous person. Do not reject for small
      details.

      Return only JSON:
      {"ok": true | false,
       "problem": "<if not ok: what is wrong, in a short phrase an image model can avoid, else empty>"}
    PROMPT

    def initialize(generator: Ai::TextGenerator.new)
      @generator = generator
    end

    # jpeg: the picture's preview. period: Project#period_look, if written. look: the picture's look
    # (Ai::ImageGenerator::LOOKS key or "custom"); told a drawn look, it stops failing whiteboard
    # sketches for "a plain drawing that lacks detail and realism" (project 51). shot: what the picture
    # was asked to show. people: how its named people look (Scene#people_notes). fiction: the scene is
    # inside a film or TV show (Scene#fiction?).
    def call(jpeg:, narration:, period: nil, look: nil, shot: nil, people: nil, fiction: false)
      prompt = [ ("Shot: #{shot.to_s.squish}" if shot.present?), "Narration: #{narration}" ].compact.join("\n")
      prompt += if fiction
        "\nSetting: a scene inside a film or TV show; its costumes, uniforms and sets are right, futuristic ones too."
      elsif period.present?
        "\nPeriod: #{period}"
      else
        "\nPeriod: none, the story is set today."
      end
      prompt += "\nPeople: #{people}" if people.present?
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
