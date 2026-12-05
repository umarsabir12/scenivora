module Ai
  # Looks at a scene's best candidates (small previews) and picks one that truly fits the scene,
  # or none. This is what keeps off-topic, wrong-era or watermarked pictures out of the video.
  class ImageVerifier
    # faces: whether the chosen picture shows any person's face (painted, drawn or photographed).
    Result = Data.define(:choice_id, :reason, :total_tokens, :cost_usd, :faces) do
      def initialize(faces: false, **rest)
        super
      end
    end

    # Up to 6 candidates in one call: the right picture is often not among the first 3. If that call
    # fails, the first 3 are checked on their own, as before.
    LETTERS = %w[A B C D E F].freeze
    FALLBACK_SIZE = 3

    DEPICTION_RULES = {
      "normal" => "",
      "no_face" => "This scene involves a revered religious figure. Reject any picture that shows this person's " \
                   "face, including paintings, miniatures and film stills.",
      "no_figure" => "This scene involves a prophet. Reject any picture that depicts this person in any form, " \
                     "including silhouettes, veiled figures, paintings and miniatures."
    }.freeze

    SYSTEM_PROMPT = <<~PROMPT.freeze
      You check pictures for one scene of a documentary video. You get the scene's narration, what the
      viewer should see, and candidate pictures labelled with letters (A to F) with their file titles and, when known, the
      Wikipedia article they come from.

      Pick the picture that shows what this scene is about. Judge by the narration; the suggested
      picture is only an idea of what might fit. A real photograph or painting of the scene's own
      person, place, unit or event from its time fits even when it shows a different moment than the
      suggestion (the sniper standing in his snow camouflage for a scene about his methods; a front-line
      photo of his battle for a scene about it). Prefer such a real picture: the alternative is an
      AI-made image. Reject a picture when:
      - it shows a different subject, person, place or event than the scene describes;
      - it is from a different era than the scene: a modern photo (an anniversary, a memorial, a museum,
        a replica, a modern aircraft or car) does not show a historical moment, even if the subject is
        similar. Use "taken" dates when given;
      - it is only "related to the theme" (any aircraft for a scene about the Wright brothers' designs,
        any crowd for a specific celebration). That is not enough;
      - its title shows it is from a different place than the scene, even if it looks right;
      - it is mostly text, a document page, a chart or a logo, unless the scene is about that;
      - it has a large watermark, burned-in subtitles or channel branding;
      - it is graphic or disturbing;
      - it is blurry, tiny or badly damaged;
      - it has visible text (map labels, captions, signs) in a language other than English;
      - it shows a real person at a clearly different age than the scene's moment: a baby or childhood
        photo never fits a scene about their adult life, nor an old man's photo a scene about his youth;
      - it shows another country than the scene's own place: a factory in Italy or a mill in England is
        not a company's mill in Massachusetts, however alike they look.
      A symbolic picture is fine only when the scene itself is about an idea rather than a specific
      moment, and it must still fit the scene's era. When the scene is about lasting effects or today,
      a modern photo of the subject is right. A scene set in a real place may show that same place's
      landscape, coast or skyline as it looks today, often from the air, when nothing in view is
      clearly modern (cars, modern buildings, people in modern clothes). You cannot identify people from their faces: judge
      people by context, clothing, era and the file title. If no picture is right, choose none.

      Return only JSON:
      {"choice": "<the letter of the picture>" | null,
       "faces": <true if the chosen picture shows any person's face, painted, drawn or photographed>,
       "reason": "<one short sentence>"}
    PROMPT

    def initialize(generator: Ai::TextGenerator.new, previews: Media::PreviewFetcher.new)
      @generator = generator
      @previews = previews
    end

    # candidates: the scene's sourced candidates, best first. Those without a usable preview are skipped.
    def call(scene:, candidates:)
      shown = []
      images = []
      candidates.each do |candidate|
        break if shown.size == LETTERS.size

        jpeg = preview(candidate)
        next unless jpeg

        shown << candidate
        images << jpeg
      end
      raise Ai::Error, "No candidate could be previewed" if shown.empty?

      begin
        ask(scene, shown, images)
      rescue Ai::Error => e
        raise if shown.size <= FALLBACK_SIZE

        Rails.logger.warn("Picture check of #{shown.size} candidates failed (#{e.message}); checking the first #{FALLBACK_SIZE}")
        ask(scene, shown.first(FALLBACK_SIZE), images.first(FALLBACK_SIZE))
      end
    end

    private
      def ask(scene, shown, images)
        result = @generator.call(system_prompt: SYSTEM_PROMPT, user_prompt: user_prompt(scene, shown),
                                 temperature: 0, json: true, images: images)
        data = JSON.parse(result.text)
        index = LETTERS.first(shown.size).index(data["choice"].to_s.strip.upcase) if data.is_a?(Hash)
        Result.new(choice_id: index && shown[index].id, reason: data.is_a?(Hash) ? data["reason"].to_s.first(300) : "",
                   faces: data.is_a?(Hash) && data["faces"] == true, total_tokens: result.total_tokens, cost_usd: result.cost_usd)
      rescue JSON::ParserError
        raise Ai::Error, "Picture check returned invalid JSON"
      end

      def preview(candidate)
        @previews.jpeg(candidate)
      rescue Media::Error, Media::Ffmpeg::Error => e
        Rails.logger.warn("No preview for candidate #{candidate.id}: #{e.message}")
        nil
      end

      def user_prompt(scene, shown)
        lines = shown.each_with_index.map do |candidate, index|
          dated = candidate.taken_on.present? ? " (taken #{candidate.taken_on})" : ""
          article = candidate.source_article.present? ? " (from the Wikipedia article \"#{candidate.source_article}\")" : ""
          "#{LETTERS[index]}: [#{candidate.media_type}] #{candidate.source_title}#{dated}#{article}"
        end
        "Narration: #{scene.text}\nSuggested picture: #{scene.plan["visual_intent"].presence || scene.text}\n" \
          "#{DEPICTION_RULES[scene.depiction]}\n\n#{lines.join("\n")}"
      end
  end
end
