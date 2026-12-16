module Ai
  # Plans the shots of a script from the project's media catalog in one call: for each paragraph the
  # catalog pictures to show, in order, or an AI image prompt when no picture fits. The pictures are
  # chosen by what they show (the catalog's descriptions), not by file names, and checked in code:
  # unknown, unusable and repeated ids are dropped, and AI prompts are capped.
  class ShotPlanner
    # shots: [Shot]. dropped: ids the model gave that don't exist, aren't usable or were used before.
    Result = Data.define(:shots, :dropped, :total_tokens, :cost_usd)
    # pictures: catalog entry hashes. ai_prompt: nil, or the illustration to make when no picture fits.
    Shot = Data.define(:paragraph, :text, :pictures, :ai_prompt)

    DEFAULT_MODEL = "gpt-6.1-terra".freeze
    MAX_PICTURES = 3
    OPENING = 4

    PROMPT = <<~PROMPT.freeze
      You are the picture editor of a documentary video. You get its script, numbered by paragraph,
      and the catalog of real pictures it can use: an id, what each picture shows and its file title.
      For each paragraph choose the pictures to show while it is read, in order: 1 to 3, more for
      longer paragraphs, or none.

      Rules:
      - Only an exact match: the picture shows the paragraph's own person, place, event or thing, in
        its era. Read the file title as well as the description: another battle, another ruler,
        another city or another century is wrong however alike it looks. A battle scene from another
        war never shows this battle; a later king's court never shows this one; a 2023 photo can't
        show a 2004 match; a club shirt never shows a national-team moment.
      - When no picture is an exact match, choose none. That paragraph gets an AI image made for it,
        which is better than a real picture of something else.
      - When the paragraph is about a moment no picture shows (a private decision, a statement, a
        speech), a picture of the same person or place from close to that time is an exact match.
      - A present-day photo shows a past event only when the paragraph is about the place itself. A
        wax figure, statue, mural or museum shows the person only when the paragraph is about that
        object. An empty or generic stadium, crowd or building only fits a paragraph about it.
      - A map only for a paragraph about territory, a route or where something lies: at most 3 maps in
        the whole video, no two alike, and none whose writing isn't in English.
      - Use each picture once in the whole video.
      - Paragraphs 1 to %<opening>d are the opening, where viewers decide to stay: give them the most
        striking real moments that fit, footage first, then action, crowds and places of the event.
        A portrait, document or object opens the video only when the paragraph is about it.
      - At most %<max_ai>d paragraphs get an AI image. Its prompt describes one documentary still in
        one or two sentences: the setting, light, objects and people. Ordinary unnamed people
        (soldiers, crowds, workers) and real people can be shown naturally, faces included; the
        Prophet Muhammad and his Companions never. No text or logos.

      Return only JSON:
      {"shots": [{"paragraph": <number>, "pictures": ["<id>", ...], "ai_prompt": "<prompt>" | null}]}
      One entry for every paragraph, in order.
    PROMPT

    def initialize(generator: Ai::ResearchGenerator.new(model: ENV.fetch("OPENAI_SHOT_MODEL", DEFAULT_MODEL)))
      @generator = generator
    end

    # paragraphs: the script's paragraph texts. catalog: entry hashes ("id", "shows", "year", "kind", "usable").
    # opening: how many paragraphs open the video, which get the strongest pictures.
    def call(paragraphs:, catalog:, max_ai_images:, opening: OPENING)
      usable = catalog.select { |picture| picture["usable"] }.index_by { |picture| picture["id"] }
      response = @generator.call(instructions: format(PROMPT, max_ai: max_ai_images, opening: opening),
                                 input: input(paragraphs, usable.values), effort: "medium")
      planned = parse(response.text)
      used = Set.new
      dropped = []
      ai_left = max_ai_images

      shots = paragraphs.each_with_index.map do |text, index|
        plan = planned[index + 1] || {}
        ids = Array(plan["pictures"]).map(&:to_s)
        pictures = ids.filter_map { |id| usable[id] if used.add?(id) }.first(MAX_PICTURES)
        dropped.concat(ids - pictures.map { |picture| picture["id"] })
        prompt = plan["ai_prompt"].to_s.squish.presence if pictures.empty? && ai_left.positive?
        ai_left -= 1 if prompt
        Shot.new(paragraph: index + 1, text: text, pictures: pictures, ai_prompt: prompt)
      end
      Result.new(shots: shots, dropped: dropped.uniq, total_tokens: response.total_tokens, cost_usd: response.cost_usd)
    end

    private
      def input(paragraphs, pictures)
        script = paragraphs.each_with_index.map { |text, index| "#{index + 1}. #{text}" }.join("\n")
        listed = pictures.map do |picture|
          people = Array(picture["people"]).presence
          tags = [ picture["kind"], ("footage" if picture["media_type"] == "video") ].compact_blank
          title = CGI.unescape(picture["page_url"].to_s[/File:(.+)\z/, 1].to_s).tr("_", " ").sub(/\.\w+\z/, "")
          "#{picture["id"]}: #{picture["shows"]}#{" (#{picture["year"]})" if picture["year"].present?}" \
            "#{" [#{people.join(", ")}]" if people}#{" {#{tags.join(", ")}}" if tags.any?}#{" file: #{title}" if title.present?}"
        end
        "Script:\n#{script}\n\nCatalog:\n#{listed.join("\n")}"
      end

      # paragraph number => the model's hash for it.
      def parse(text)
        data = JSON.parse(text.to_s[/\{.*\}/m].to_s)
        raise Ai::Error, "Shot planner returned no shots" unless data.is_a?(Hash) && data["shots"].is_a?(Array)

        data["shots"].select { |shot| shot.is_a?(Hash) }.index_by { |shot| shot["paragraph"].to_i }
      rescue JSON::ParserError
        raise Ai::Error, "Shot planner returned invalid JSON"
      end
  end
end
