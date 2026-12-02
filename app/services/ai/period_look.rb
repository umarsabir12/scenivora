module Ai
  # A short era tag for the image model: the country and years and what people wore, then "Nothing
  # modern." (and "No guns in view" for a story about fighting).
  # Written once per video from its research by the cheap model (well under a cent) and added to
  # every AI picture's prompt. Without it the image model guessed: project 42's Finnish soldiers of
  # 1940 came out with modern assault rifles, American helmets and a Russian-looking uniform.
  class PeriodLook
    Result = Data.define(:text, :total_tokens, :cost_usd)

    MAX_CHARACTERS = 220
    MAX_FACTS = 20
    NOTHING_MODERN = "Nothing modern.".freeze

    # A short era tag only. The first version named the soldiers and their rifles, and every picture
    # became armed soldiers (project 43); the second described "the sprawling gardens of Windsor Castle"
    # in "a crisp autumn" with people in suits and dresses, and all 16 pictures of project 47 became a
    # crowd on a castle lawn. Each scene's own shot leads; this only fixes the era.
    SYSTEM_PROMPT = <<~PROMPT.freeze
      You brief an image model that draws scenes for a documentary. From the topic and research facts,
      write one line of at most 20 words: the country and years, then what anyone in view would wear
      (cut, colours, headgear). Example: "England, 1936. Anyone in view wears 1930s clothes: dark
      three-piece suits and fedoras, or calf-length dresses and small hats." Never add people: a shot of
      a room or an object stays empty. No places within the country, no season, weather,
      light, landscape or buildings, no crowds, no actions, no names of real people, no quotes, no
      writing. Return only the line.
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

      text = "#{text} #{NOTHING_MODERN}"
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
