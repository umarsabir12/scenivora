module Ai
  # Asks the text model for one search plan per scene, in a single call per project.
  # Commons is the only source in v1; Pixabay and vision checks come later (see docs/TODO.md).
  class ScenePlanner
    DEPICTIONS = %w[normal no_face no_figure].freeze

    # fiction: the beat shows a scene inside a film, TV show, play or game, so the story's era tag
    # (Project#period_look) doesn't dress it. present_day: the beat shows today in a story set in the
    # past (historians now, a memorial visit), so the era tag doesn't dress it either: project 58's and
    # project 59's historians came out in 1960s and 1940s suits. place: where and when the beat happens,
    # for an AI picture when the shot itself can't be drawn (Scene#scene_ai_prompt).
    Plan = Data.define(:position, :visual_intent, :subject_type, :search_queries, :ai_fallback_allowed, :prefer, :depiction,
                       :articles, :fiction, :present_day, :place) do
      def initialize(prefer: "image", depiction: "normal", articles: [], fiction: false, present_day: false, place: "", **rest)
        super
      end
    end
    # topic_depiction: the rule the whole video needs, applied to every scene at least.
    # articles: Wikipedia articles about the whole topic; their pictures form the project's library.
    Result = Data.define(:plans, :total_tokens, :cost_usd, :topic_depiction, :articles) do
      def initialize(topic_depiction: "normal", articles: [], **rest)
        super
      end
    end

    SUBJECT_TYPES = %w[real_person real_place historical_event object generic_scene abstract].freeze
    UNPLANNED_SUBJECT = "object".freeze
    MAX_QUERIES = 4
    MAX_TOPIC_ARTICLES = 6
    MAX_BEAT_ARTICLES = 2
    MAX_PLACE = 120

    SYSTEM_PROMPT = <<~PROMPT.freeze
      You are the visual director for a documentary-style video. Input: a topic and a narration
      split into numbered scenes ("beats"), each with its duration in seconds.

      Return a JSON object with the video's depiction rule and one entry per beat, in this shape:
      {"topic_depiction": "normal" | "no_face" | "no_figure",
       "articles": ["<up to 6 exact English Wikipedia article titles about the topic>"],
       "beats": [
        {
          "beat": <number>,
          "opening": "<the first 4 words of that beat's narration, copied exactly>",
          "subject": "<by name: the real person, place, ship, building or event this beat shows>",
          "articles": ["<0-2 exact English Wikipedia article titles about that subject>"],
          "visual_intent": "<one camera shot: its size (close-up, medium or wide), the one subject in frame and what it is doing>",
          "subject_type": "real_person" | "real_place" | "historical_event" | "object" | "generic_scene" | "abstract",
          "search_queries": ["<4 queries of 2-4 words, from specific to broad; the last is usually the main name or place>"],
          "ai_fallback_allowed": true | false,
          "prefer": "video" | "image",
          "depiction": "normal" | "no_face" | "no_figure",
          "fiction": true | false,
          "present_day": true | false,
          "place": "<where and when the beat happens, as a camera would see it, in a few words: 'a hotel ballroom, 1967'>"
        }
      ]}

      Rules:
      - Return exactly one entry per beat, in order, even when two beats show the same thing. Never
        merge, skip or reorder beats: each entry describes the beat whose number and opening it gives.
      - Use what you know of the real history, not only the narration's words. When the narration says
        "a ship", "his mother" or "the palace", the subject, visual_intent, queries and articles name
        the real ship, person or place: for Napoleon's exile, "the ship" is HMS Northumberland and
        "his last home" is Longwood House.
      - Articles: their pictures are searched first, so name narrow articles about the specific people,
        places, ships, buildings and events the video shows, not broad ones whose pictures are about
        other things ("World War II", "History of Greece", "British royal family"). Give most beats
        1-2 articles: the specific subject of that beat, even when it is also a topic article. Use the
        exact English Wikipedia article title. Add the disambiguation in brackets for ships, people and
        places that share a name, e.g. 'HMS Calypso (D61)', 'Prince Philip, Duke of Edinburgh'. Do not
        invent articles. If unsure one exists, leave it out.
      - Queries must be concrete ("Mullaghmore harbour Sligo", "Westminster Abbey 1979"), never vague ("sad scene").
      - The image search matches every word, so a long query finds nothing: keep every query to 2-4
        words, the name of the event, place, ship, building or person plus at most a year or one telling
        word ("Molasses Flood 1919", "USS Nantucket", "Atlantic Avenue Elevated 1919"), and drop
        abstract words such as "symbolism", "chaos", "concept" or "legacy".
        Example: ["Lahore Resolution 1940", "Minar-e-Pakistan", "Lahore"].
      - Search the way an archive labels its photos: use the specific names of places, structures,
        machines, ships, people and events, not generic descriptions. For digging the Panama Canal write
        "Culebra Cut steam shovel", not "workers digging canal"; for a disease campaign name the doctor
        ("William Gorgas") or the work ("mosquito extermination Panama").
      - Real people: search for real photos first, and set ai_fallback_allowed to false for close-ups of a real person.
      - Never plan graphic violence, injuries or bodies. Show the calm around the moment instead (an empty room, the sea, candles).
      - visual_intent is one shot a camera could take, starting with its size: "Close-up of a man's hand
        signing a paper on a wooden desk", "Medium shot of a man speaking into a 1930s microphone in a
        small study", "Wide shot of a castle on a hill at dusk". Name one subject and what it does.
        Never write "symbolizing", "representing", "highlighting", "a symbolic representation" or
        "the context of": an image model can't draw an idea.
      - Vary the shots: mostly close-ups and medium shots of one person, hands, an object or a room. At
        most one wide shot in any three beats, and a crowd only when the narration is about many people.
        People talking, discussing or explaining at most twice in the whole video: show the thing they
        talk about instead (for a bigger mortgage, keys to a large house; for a raise, coins dropping
        into a jar).
      - Do not use the same subject_type for more than 3 beats in a row.
      - Depiction of revered religious figures: use "no_figure" for any scene that involves a prophet
        (for example the Prophet Muhammad, Jesus or Moses): they must not be shown in any form. Use
        "no_face" for scenes centred on the Prophet's companions (Sahaba), the Ahl al-Bayt or the Islamic
        saints (awliya, such as Abdul Qadir Jilani or Data Ganj Bakhsh): they may appear only from behind, in
        silhouette or far away. Everything else is "normal". For "no_figure" and "no_face" beats the
        visual_intent must already follow the rule (e.g. "cavalry silhouettes on a ridge at dawn").
      - visual_intent never names a brand, company, product name, logo or the words on a sign: describe the
        kind of place or thing instead ("a video rental store", "a red mail envelope", "a streaming
        service on a TV"), because the picture would spell it out, often wrong. Nor a team on a uniform
        or jersey: "a 1940s baseball uniform", not "a Kansas City Monarchs uniform".
      - visual_intent never needs writing to make sense: no labelled diagrams, charts, notes or signs
        with messages, documents, calendars with dates, logos, brand names, or screens with text, because image models
        draw writing as gibberish. Show people, places, objects and actions instead (for "deadlines
        feel heavier as they near", a figure straining under a growing boulder, not a calendar).
        Never write "written on it", "a note with", "a card with", "a formula", "a diagram" or "a
        list of": for a plan or a method, show someone doing it. Never plan a timeline, graphic,
        montage, comparison, question mark, title card or "visual representation/metaphor" either:
        each beat is one real moment a camera could have filmed.
      - fiction is true when the beat shows a scene inside a film, TV show, play, novel or game (its
        characters, costumes, sets, starships), not the real world; otherwise false.
      - present_day is true when the beat shows today, after 2000, rather than the story's own time:
        historians or experts now, a museum, memorial or archive visited today, a modern interview.
        Its visual_intent then starts with "Modern-day" and its place gives today's year. A beat about
        the past, or about the story's time, is false.
      - place names no organisation, brand or sign, only the kind of place and the year: it is drawn,
        and names come out written on the walls.
      - topic_depiction is the rule for the whole video: "no_face" when the video is about a companion
        of the Prophet or another revered figure (every scene then follows it, including battles and
        maps), "no_figure" when it is about a prophet, otherwise "normal".
      - Prefer video for beats 1 and 2 (the hook) and for action: travel, crowds, vehicles, weather,
        battles, ceremonies. Prefer images for portraits and documents.
      - Return only the JSON object.
    PROMPT

    def self.estimated_cost(script_text, scene_count)
      model = ENV.fetch("OPENAI_TEXT_MODEL", Ai::TextGenerator::DEFAULT_MODEL)
      rates = Ai::TextGenerator::PRICING_PER_MILLION.fetch(model, { input: 0, output: 0 })
      input_tokens = SYSTEM_PROMPT.length / 4 + script_text.split.size * 4 / 3 + scene_count * 30
      output_tokens = scene_count * 115 + 40
      ((input_tokens * rates[:input] + output_tokens * rates[:output]) / 1_000_000).to_d.round(5)
    end

    # Used when the topic was researched before the script: the plan follows that research and uses
    # the pictures already found in its articles, so the cheap model can plan well.
    RESEARCHED_PROMPT = <<~PROMPT.freeze
      The topic has been researched already. Plan from the facts, visual subjects and article titles
      given after the narration, not from memory. Name only articles from that list. The pictures
      already found in those articles are listed too: where one fits a beat, name its article in that
      beat's "articles" and describe the picture in the visual_intent, so the beat can use it.

    PROMPT
    MAX_PICTURES_SHOWN = 60

    def initialize(generator: Ai::TextGenerator.new)
      @generator = generator
    end

    # scenes: records with position, text and duration_ms. research: the project's stored research
    # (facts, articles, visual_subjects), when the script was written from it. pictures: short
    # descriptions of the pictures found in the research articles.
    # Scenes the answer skipped, or whose entry quotes another scene's opening, are asked for once
    # more on their own: the cheap model sometimes merges beats and slides the rest onto the wrong
    # scenes (19 scenes once came back as 14 entries, the last ones describing later scenes).
    def call(topic:, scenes:, research: nil, pictures: [])
      data, tokens, cost = ask(topic, scenes, research, pictures)
      missing = scenes.reject { |scene| beat_for(data, scene) }
      if missing.any?
        retried, more_tokens, more_cost = ask(topic, missing, research, pictures)
        kept = (scenes - missing).filter_map { |scene| beat_for(data, scene) }
        data = data.merge("beats" => kept + Array(retried["beats"]))
        tokens += more_tokens
        cost += more_cost
      end

      plan = result_from(data, scenes, total_tokens: tokens, cost_usd: cost, topic: topic)
      research ? only_researched_articles(plan, research) : plan
    end

    # The research, written out after the narration.
    def self.research_notes(research, pictures)
      subjects = Array(research["visual_subjects"]).map do |subject|
        "- #{subject["name"]}#{" (article: #{subject["article"]})" if subject["article"]}#{" #{subject["year"]}" if subject["year"]}"
      end
      [
        "\n\nResearch facts:", *Array(research["facts"]).map { |fact| "- #{fact}" },
        "\nArticles: #{researched_articles(research).join("; ")}",
        "\nVisual subjects:", *subjects,
        "\nPictures found in those articles:", *(pictures.any? ? pictures.first(MAX_PICTURES_SHOWN).map { |picture| "- #{picture}" } : [ "- none" ])
      ].join("\n")
    end

    # The research's article titles, which were checked against Wikipedia when it was made.
    def self.researched_articles(research)
      (Array(research["articles"]) + Array(research["visual_subjects"]).filter_map { |subject| subject["article"] }).uniq
    end

    def self.user_prompt(topic, scenes)
      beats = scenes.map { |scene| "Beat #{scene.position} (#{(scene.duration_ms / 1000.0).round(1)} s): #{scene.text}" }
      "Topic: #{topic}\n\n#{beats.join("\n")}\n\nThere are #{scenes.size} beats: return #{scenes.size} entries."
    end

    # Shared with the Director, which answers in the same shape.
    def result_from(data, scenes, total_tokens:, cost_usd:, topic: "")
      topic_depiction = DEPICTIONS.include?(data["topic_depiction"]) ? data["topic_depiction"] : "normal"
      plans = plans_from(data, scenes)
      plans = only_revered_hidden(plans, scenes, topic) if topic_depiction == "normal"
      Result.new(plans: plans, total_tokens: total_tokens, cost_usd: cost_usd, topic_depiction: topic_depiction,
                 articles: titles(data["articles"], MAX_TOPIC_ARTICLES))
    end

    # Words that name a prophet or a revered figure of Islam (or another faith). A scene that hides
    # people must name one of them, in its topic, narration or picture idea.
    REVERED = /\b(?:prophets?|muhammad|mohammed|messenger\s+of\s+(?:allah|god)|sahab[a-z]*|companions?|caliphs?|khalifa|
                 ahl\s+al-bayt|imams?|abu\s+bakr|umar|omar|uthman|ali\s+ibn|khalid\s+ibn|hamza|bilal|khadija|aisha|fatima|
                 hasan|husayn|hussain|awliya|auliya|jesus|moses|abraham|ibrahim|musa|isa|mary|maryam)\b|ﷺ/ix

    private
      def ask(topic, scenes, research, pictures)
        prompt = self.class.user_prompt(topic, scenes)
        prompt += self.class.research_notes(research, pictures) if research
        result = @generator.call(system_prompt: (research ? RESEARCHED_PROMPT : "") + SYSTEM_PROMPT, user_prompt: prompt,
                                 temperature: 0.2, json: true)
        [ parse_json(result.text), result.total_tokens.to_i, result.cost_usd.to_d ]
      end

      # The answer's entry for this scene, or nil when it skipped the scene or the entry quotes another
      # scene's opening words.
      def beat_for(data, scene)
        beat = Array(data["beats"]).find { |entry| entry.is_a?(Hash) && entry["beat"].to_i == scene.position }
        beat if beat && opening_matches?(beat["opening"], scene.text)
      end

      # Compares the first few words, ignoring case, punctuation and apostrophes. An entry without an
      # opening (the Director's answers have none) is taken on its number alone.
      def opening_matches?(opening, text)
        quoted = words(opening)
        return true if quoted.empty?

        count = [ quoted.size, 3 ].min
        quoted.first(count) == words(text).first(count)
      end

      def words(text)
        text.to_s.downcase.delete("'’").scan(/[[:alnum:]]+/)
      end

      # The cheap model can invent titles. With research, only its checked titles are kept, so no
      # search is wasted on an article that doesn't exist.
      def only_researched_articles(result, research)
        allowed = self.class.researched_articles(research)
        keep = ->(titles) { titles & allowed }
        result.with(articles: keep.call(result.articles),
                    plans: result.plans.transform_values { |plan| plan.with(articles: keep.call(plan.articles)) })
      end

      def parse_json(text)
        data = JSON.parse(text)
        data.is_a?(Hash) ? data : {}
      rescue JSON::ParserError
        raise Ai::Error, "Scene planner returned invalid JSON"
      end

      # A scene still without an entry gets a plan with no queries. It counts as a scene with a subject,
      # not a mood scene, so it gets an AI image when nothing fits rather than unrelated filler footage.
      def plans_from(data, scenes)
        scenes.to_h do |scene|
          beat = beat_for(data, scene) || { "subject_type" => UNPLANNED_SUBJECT, "ai_fallback_allowed" => true }
          [ scene.position, plan_for(scene.position, beat) ]
        end
      end

      def plan_for(position, beat)
        subject = beat["subject_type"].to_s
        Plan.new(
          position: position,
          visual_intent: beat["visual_intent"].to_s,
          subject_type: SUBJECT_TYPES.include?(subject) ? subject : "generic_scene",
          search_queries: Array(beat["search_queries"]).map { |q| q.to_s.strip }.reject(&:empty?).first(MAX_QUERIES),
          ai_fallback_allowed: beat["ai_fallback_allowed"] == true,
          prefer: beat["prefer"] == "video" ? "video" : "image",
          depiction: DEPICTIONS.include?(beat["depiction"]) ? beat["depiction"] : "normal",
          articles: titles(beat["articles"], MAX_BEAT_ARTICLES),
          fiction: beat["fiction"] == true,
          present_day: beat["present_day"] == true,
          place: beat["place"].to_s.squish.first(MAX_PLACE)
        )
      end

      # In an ordinary video the cheap model sometimes hides an ordinary person's face too: project 42
      # marked Simo Häyhä's scenes "no_face", and the picture check then threw out five real photos of
      # him. A scene keeps a hiding rule only when it, or the topic, names a revered figure; a video
      # about one is "no_face" or "no_figure" as a whole and is never relaxed here.
      def only_revered_hidden(plans, scenes, topic)
        plans.to_h do |position, plan|
          scene = scenes.find { |candidate| candidate.position == position }
          text = [ topic, scene&.text, plan.visual_intent ].join(" ")
          if plan.depiction != "normal" && !text.match?(REVERED) && !text.match?(Project::REVERED) && !text.match?(Project::PROPHET)
            Rails.logger.info("Scene #{position} hides people but names no revered figure; showing them normally")
            plan = plan.with(depiction: "normal")
          end
          [ position, plan ]
        end
      end

      def titles(list, limit)
        Array(list).map { |title| title.to_s.squish }.reject(&:empty?).uniq.first(limit)
      end
  end
end
