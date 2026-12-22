module Ai
  # Film Agent's plan: turns a brief into a whole film in one call: a title, then the shots in order,
  # each with what the voice says, what the camera shows, its length (one the engine offers), who is in
  # it (one of the user's characters, by name) and whether it carries on from the shot before (it then
  # starts from that shot's last frame, so the cut flows) or opens somewhere new (it gets its own start
  # picture). Checked in code: lengths snapped to the engine's, unknown characters dropped, texts
  # capped. One gpt-6.1-terra call (no web search): $0.011 for a 30-second film (measured 2026-12-19).
  class FilmPlanner
    # shots: [Shot], in order. Shot#character: the listed name, or nil.
    Result = Data.define(:title, :shots, :total_tokens, :cost_usd)
    Shot = Data.define(:narration, :prompt, :duration, :character, :continues)

    DEFAULT_MODEL = "gpt-6.1-terra".freeze
    # Words a second the narration is written for (Project::WORDS_PER_MINUTE), so each line fits its clip.
    WORDS_PER_SECOND = Project::WORDS_PER_MINUTE / 60.0
    # Clips longer than this drift (faces and places change within the clip), so shots stay short.
    LONGEST_PREFERRED = 10

    PROMPT = <<~PROMPT.freeze
      You are the director of a short narrated film made of AI video clips. You get the user's brief,
      the film's length, the clip lengths the video engine offers and the characters the user keeps.
      Plan the whole film.

      The film:
      - A voice narrates the whole film. Write the narration as one story with a strong first line
        (a question, a surprise or a stake) and a clear ending; plain spoken English, short sentences.
      - About %<words>d words of narration in all (%<seconds>d seconds at %<pace>d words a minute).
      - Split it into %<fewest>d to %<most>d shots, in order; their lengths add up to about %<seconds>d
        seconds. Each shot is one continuous clip while its narration line is spoken.
      - Each shot's length is one of: %<durations>s seconds. Prefer %<preferred>s seconds: longer clips
        drift and faces change.
      - Pace the cuts to the story: action, chases and fights cut fast, mostly %<shortest>d-second shots;
        calm or emotional moments may hold longer.
      - A shot's narration fits its length: %<word_caps>s. A shot may have no narration (pure action).

      Each shot's scene (what the camera shows), at most 70 words, present tense. A video engine
      animates it from a start picture, so it needs movement more than looks:
      - Start with the action: one clear movement that fills the clip and finishes in it, who makes
        it, how fast and with what force ("Mira lunges forward and sweeps her sword low and fast").
        Then one camera movement (slow push-in, tracking, pan, crane, handheld).
      - Then the setting in the same words every shot it stays there: the place, time of day,
        weather and light ("a rain-soaked market rooftop at night, lanterns glowing through the
        rain"), so the shots match.
      - One continuous shot. No cuts, no scene list, no sound or dialogue notes, no visual style words
        (photo, painting, vintage: the look is added separately).
      - A character from the list who is in the shot is named exactly as listed, with a short tag of
        at most five words, the same every time ("Kael, the scarred mercenary"): their pictures
        carry how they look, so don't list their clothes. Use only the listed characters by name;
        anyone else is an ordinary unnamed person, described briefly and the same way each time.
      - Fights, sport and stunts: one person makes one move per shot (a swing, a duck, a leap, a
        throw); anyone else reacts from a step away. No weapons or bodies meeting on screen, no
        grappling, nothing passed from hand to hand: video engines tangle them. The cut between
        shots shows the hit or the catch.
      - Everyone the narration line has doing something is in that shot's scene, doing it.
      - At most two listed characters in one shot. "character" is the one the camera follows: their
        face is kept the same from shot to shot, so give the most important person of the shot.
      - "continues": true whenever the shot stays in the same place right after the shot before, even
        when the camera follows someone else (the clip starts from the last frame of that shot, so the
        cut flows). false only when it opens a new place or time: it gets its own start picture. The
        first shot is always false. Keep a scene in one place for a few shots rather than jumping
        around: the film feels like one piece.

      Rules:
      - Facts: only what is well known and certain. Never invent a quote, a number, a date or an event.
        If the brief is a story you can't confirm, tell it as a story, not as history.
      - The Prophet Muhammad, any other prophet and his Companions (the Sahaba) are never shown at
        all, not even from behind: show the place, the landscape, objects or unnamed crowds at a
        distance instead. An Islamic saint (wali) is never shown with a face: from behind, in
        silhouette or far away.
      - No text, captions, signs, logos, scoreboards or watermarks in any scene. No graphic violence,
        blood or injuries.

      Return only JSON:
      {"title": "<film title, at most 60 characters>",
       "shots": [{"narration": "<line>", "scene": "<scene>", "seconds": <length>,
                  "character": "<listed name>" | null, "continues": true | false}]}
    PROMPT

    def initialize(generator: Ai::ResearchGenerator.new(model: ENV.fetch("OPENAI_FILM_MODEL", DEFAULT_MODEL)))
      @generator = generator
    end

    # brief: the user's topic or story. seconds: the film's target length. durations: the clip lengths
    # the engine offers. characters: [{ "name" =>, "description" => }] the planner may cast.
    def call(brief:, seconds:, durations:, characters: [])
      durations = durations.sort
      preferred = durations.select { |length| length <= LONGEST_PREFERRED }.presence || [ durations.first ]
      instructions = format(PROMPT, words: (seconds * WORDS_PER_SECOND).round, seconds: seconds, pace: Project::WORDS_PER_MINUTE,
                                    fewest: (seconds / preferred.max.to_f).ceil, most: [ (seconds / durations.first.to_f).ceil, Film::AGENT_MAX_SHOTS ].min,
                                    shortest: durations.first, word_caps: word_caps(preferred),
                                    durations: durations.to_sentence(two_words_connector: " or ", last_word_connector: " or "),
                                    preferred: preferred.to_sentence(two_words_connector: " or ", last_word_connector: " or "))
      response = @generator.call(instructions: instructions, input: input(brief, characters), effort: "medium")
      data = parse(response.text)
      names = characters.to_h { |character| [ character["name"].to_s.downcase.strip, character["name"] ] }

      shots = data["shots"].first(Film::AGENT_MAX_SHOTS).each_with_index.filter_map do |shot, index|
        narration = shot["narration"].to_s.squish.truncate(FilmShot::MAX_NARRATION, separator: " ")
        prompt = shot["scene"].to_s.squish.truncate(Creation::MAX_VIDEO_PROMPT, separator: " ")
        next if prompt.blank?

        Shot.new(narration: narration, prompt: prompt, duration: fit(shot["seconds"], narration, durations),
                 character: names[shot["character"].to_s.downcase.strip], continues: index.positive? && shot["continues"] == true)
      end
      raise Ai::Error, "Film planner returned no shots" if shots.empty?

      title = data["title"].to_s.squish.truncate(FilmShot::MAX_TITLE, separator: " ").presence || brief.to_s.squish.truncate(FilmShot::MAX_TITLE, separator: " ")
      Result.new(title: title, shots: shots, total_tokens: response.total_tokens, cost_usd: response.cost_usd)
    end

    private
      def input(brief, characters)
        cast = characters.map { |character| "- #{character["name"]}: #{character["description"].to_s.squish.presence || "no description"}" }
        "Brief:\n#{brief.to_s.strip}\n\nCharacters:\n#{cast.any? ? cast.join("\n") : "(none)"}"
      end

      # "a 5-second shot at most 12 words, a 10-second shot at most 25 words", at the narration's pace.
      def word_caps(lengths)
        lengths.map { |length| "a #{length}-second shot at most #{(length * WORDS_PER_SECOND).floor} words" }.join(", ")
      end

      # The engine's length nearest the one asked for, but never shorter than its line takes to say.
      def fit(seconds, narration, durations)
        spoken = (narration.split.size / WORDS_PER_SECOND).ceil
        wanted = [ seconds.to_i, spoken ].max
        durations.find { |length| length >= wanted } || durations.max
      end

      def parse(text)
        data = JSON.parse(text.to_s[/\{.*\}/m].to_s)
        unless data.is_a?(Hash) && data["shots"].is_a?(Array) && data["shots"].any?
          raise Ai::Error, "Film planner returned no shots"
        end

        data.merge("shots" => data["shots"].select { |shot| shot.is_a?(Hash) })
      rescue JSON::ParserError
        raise Ai::Error, "Film planner returned invalid JSON"
      end
  end
end
