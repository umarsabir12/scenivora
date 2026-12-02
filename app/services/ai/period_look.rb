module Ai
  # One line for the image model on how the video's time and place look: years, country and side,
  # clothing and uniforms, weapons, vehicles and tools, season and landscape, and what must not appear.
  # Written once per video from its research by the cheap model (well under a cent) and added to
  # every AI picture's prompt. Without it the image model guessed: project 42's Finnish soldiers of
  # 1940 came out with modern assault rifles, American helmets and a Russian-looking uniform.
  class PeriodLook
    Result = Data.define(:text, :total_tokens, :cost_usd)

    MAX_CHARACTERS = 600
    MAX_FACTS = 20

    # The setting only. The first version also named the soldiers and their rifles, and every picture
    # became armed soldiers, the village and the hospital bed included (project 43).
    SYSTEM_PROMPT = <<~PROMPT.freeze
      You brief an image model that draws scenes for a documentary. From the topic and research facts,
      write at most 45 words on how the story's main time and place look, as a setting for any scene:
      the years and country, the season, weather, light and landscape, the buildings, and the colours
      and headgear of what people wore. Never mention weapons, soldiers, battles or what anyone is
      doing: each scene says who is in it. End with "Never:" and what must not appear (modern
      clothing, buildings or vehicles, other countries' uniforms, anything after the period).
      Say only what the facts state or the era makes certain. No names of real people, no quotes, no
      writing. Return only the paragraph.
    PROMPT

    # Image models draw any old rifle as a modern assault rifle (FLUX klein gave a 1940 Finnish sniper
    # AK-style rifles, even told to avoid modern weapons), so a story about fighting keeps guns out of
    # its AI pictures. The real photos show the actual weapons.
    WAR = /\b(?:wars?|battles?|armies|army|soldiers?|snipers?|regiments?|battalions?|troops|infantry|front\s+line|siege|rifles?)\b/i
    NO_GUNS = "No guns in view: any weapon is slung out of sight.".freeze

    def initialize(generator: Ai::TextGenerator.new)
      @generator = generator
    end

    def call(topic:, research:)
      facts = Array(research["facts"]).first(MAX_FACTS).map { |fact| "- #{fact}" }
      result = @generator.call(system_prompt: SYSTEM_PROMPT, temperature: 0.2,
                               user_prompt: "Topic: #{topic}\n\nResearch facts:\n#{facts.join("\n")}")
      text = whole_sentences(result.text.to_s.squish.delete("\""))
      raise Ai::Error, "The period look came back empty" if text.blank?

      text = "#{text} #{NO_GUNS}" if [ topic, *Array(research["facts"]) ].join(" ").match?(WAR)

      Result.new(text: text, total_tokens: result.total_tokens, cost_usd: result.cost_usd)
    end

    private
      # A paragraph over the limit loses its last sentences, not half a word: the first answer
      # (project 43) ran to about 70 words and was cut in the middle of its "Never:" list.
      def whole_sentences(text)
        return text if text.length <= MAX_CHARACTERS

        cut = text.first(MAX_CHARACTERS)
        stop = cut.rindex(/[.;](?=\s)|[.;]\z/)
        stop && stop > MAX_CHARACTERS / 2 ? cut[0..stop] : cut
      end
  end
end
