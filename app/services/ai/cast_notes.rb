module Ai
  # How each real, named person a video's AI pictures show looks at the time of its story: sex, age,
  # ethnicity and skin colour, nothing more. The model fills those four fields and the words are put
  # together here: asked for hair and "one telling feature" too, gpt-4o-mini gave Martin Luther King Jr.
  # glasses and Gene Roddenberry a moustache, neither true (project 58). Written once per video by the
  # cheap model (well under a cent), put after each name in a picture's prompt (Scene#with_looks), and
  # given to the picture check. Without it the image model guessed from the name alone: project 58
  # drew Nichelle Nichols, a Black actress, as a different woman in each scene, a white one in three.
  class CastNotes
    # people: [{ "name", "also_called" => [...], "looks" }].
    Result = Data.define(:people, :total_tokens, :cost_usd)

    MAX_PEOPLE = 8
    MAX_ALIASES = 4
    MAX_LOOKS = 200
    MAX_FACTS = 20
    SUFFIXES = %w[jr jr. sr sr. ii iii iv].freeze

    # Names left out of the cast whatever the model says: a title (Prophet, ﷺ), an Islamic saint or a
    # Companion by full name (Project::REVERED, "Abdul Qadir Jilani"), or a revered
    # figure's name on its own or followed by ibn, bint or al- ("Umar ibn al-Khattab", "Abu Bakr").
    # ScenePlanner::REVERED, a wider net for whole scenes, also dropped Abraham Lincoln, Mary Seacole,
    # Omar Bradley and Moses Malone, whose faces then changed from scene to scene.
    REVERED_NAME = /\b(?:prophets?|messengers?\s+of|sahab[a-z]*|companions?\s+of|caliphs?|hazrat|awliya|auliya|pbuh)\b|ﷺ|
                    \A(?:the\s+)?(?:muhammad|mohammed|jesus|moses|abraham|ibrahim|musa|isa|mary|maryam|umar|omar|ali|uthman|
                    abu\s+bakr|khadija|aisha|fatima|hamza|bilal|hasan|husayn|hussain|khalid|zubayr|talha|salman)
                    (?:\s+(?:ibn|bint|bin)\b|\s+al-|\s*[,(]|\z)/ix

    SYSTEM_PROMPT = <<~PROMPT.freeze
      You brief an image model that draws the scenes of a documentary about real people. From the
      topic, the research facts and the scenes, list every real, named person the scenes name (at most
      #{MAX_PEOPLE}), including people off screen whom the scenes name, and for each give only:
      - sex: "man" or "woman";
      - born: the year they were born;
      - year: the year of the story's main events, when the scenes happen;
      - age: their age in years in that year;
      - ethnicity: a short adjective ("African American", "Pakistani", "white American");
      - skin: their skin colour in two or three words ("dark brown", "fair").
      Nothing else: no hair, glasses, beard, build, clothes, mood or manner.

      - Leave out prophets, the Companions of the Prophet Muhammad and the Islamic saints (awliya).
      - also_called: the other names the scenes use for the same person, such as a surname used alone
        ("King"), a title ("Dr. King") or a role they played on screen ("Uhura" for Nichelle Nichols).

      Return only JSON:
      {"people": [{"name": "<full name as the scenes write it>", "also_called": ["<other names>"],
                   "sex": "man", "born": 1929, "year": 1967, "age": 38, "ethnicity": "<adjective>", "skin": "<colour>"}]}
    PROMPT

    def initialize(generator: Ai::TextGenerator.new)
      @generator = generator
    end

    # scenes: the narration lines. research: the project's stored research, or nil. The research's own
    # list of the people in the story goes first, so none is missed: one run of project 58 left out
    # Gene Roddenberry, named in three scenes, and the run before kept him.
    def call(topic:, scenes:, research: nil)
      facts = Array(research && research["facts"]).first(MAX_FACTS).map { |fact| "- #{fact}" }
      people = Array(research && research["visual_subjects"]).filter_map do |subject|
        subject["name"].to_s.squish.presence if subject.is_a?(Hash) && subject["kind"] == "person"
      end.uniq.first(MAX_PEOPLE)
      prompt = [ "Topic: #{topic}", ("People in the story (describe each one): #{people.join("; ")}" if people.any?),
                 ("Research facts:\n#{facts.join("\n")}" if facts.any?),
                 "Scenes:\n#{scenes.map { |line| "- #{line}" }.join("\n")}" ].compact.join("\n\n")
      result = @generator.call(system_prompt: SYSTEM_PROMPT, user_prompt: prompt, temperature: 0, json: true)
      Result.new(people: people_from(result.text, prompt), total_tokens: result.total_tokens, cost_usd: result.cost_usd)
    end

    private
      # Only people, and other names, that the topic, facts or scenes (source) write: asked for people
      # "behind the camera (a producer, a writer)", the model sent "Producer Name", also called "Name"
      # (project 58), which would have matched the word in any prompt.
      def people_from(text, source)
        data = JSON.parse(text.to_s)
        list = data.is_a?(Hash) ? Array(data["people"]) : []
        list.select { |person| person.is_a?(Hash) }.filter_map do |person|
          name = person["name"].to_s.squish
          looks = looks_from(person)
          next if name.blank? || looks.blank? || !named?(source, name) || [ REVERED_NAME, Project::REVERED, Project::PROPHET ].any? { |rule| name.match?(rule) }

          aliases = [ surname(name), *Array(person["also_called"]).map { |other| other.to_s.squish } ].compact_blank.uniq.select { |other| named?(source, other) } - [ name ]
          { "name" => name, "also_called" => aliases.first(MAX_ALIASES), "looks" => looks }
        end.first(MAX_PEOPLE)
      rescue JSON::ParserError
        raise Ai::Error, "The cast notes came back as invalid JSON"
      end

      # "a 34-year-old African American woman, dark brown skin", from the four fields; whatever else the
      # model sent is ignored. Blank without a sex or an ethnicity: too little to steer a face.
      def looks_from(person)
        sex = person["sex"].to_s.squish.downcase.presence_in(%w[man woman])
        ethnicity = person["ethnicity"].to_s.squish.first(40).presence
        return "" unless sex && ethnicity

        age = age_from(person)
        skin = person["skin"].to_s.squish.downcase.delete_suffix(" skin").first(30).presence
        who = [ ("#{age}-year-old" if age.between?(1, 110)), ethnicity, sex ].compact.join(" ")
        [ "#{who.match?(/\A(?:[aeiou]|8|11-|18-)/i) ? "an" : "a"} #{who}", ("#{skin} skin" if skin) ].compact.join(", ").first(MAX_LOOKS)
      end

      # The age worked out here from the birth year and the story's year when the model gives both: asked
      # for the age alone, gpt-4o-mini made Bruce Lee 32 and James Yimm Lee 34 in 1964 (project 69); they
      # were 24 and 44.
      def age_from(person)
        born = person["born"].to_i
        year = person["year"].to_i
        return year - born if born.between?(1, year - 1) && year <= Date.current.year

        person["age"].to_i
      end

      # The name, or its surname, as whole words in the source.
      def named?(source, name)
        [ name, surname(name) ].compact.any? { |word| source.match?(/(?<![[:alnum:]])#{Regexp.escape(word)}(?![[:alnum:]])/i) }
      end

      # The surname the narration mostly uses ("Nichols"), which the model left out of also_called in
      # project 58. nil for a one-word name or a short one ("Li"), which would match too much.
      def surname(name)
        words = name.split.reject { |word| SUFFIXES.include?(word.downcase.delete(",")) }
        words.last if words.size > 1 && words.last.length > 2
      end
  end
end
