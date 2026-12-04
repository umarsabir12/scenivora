module Ai
  # "Suggest with AI" on the Characters page: writes how a character looks (age, face, hair, build,
  # clothes) from its name, and from the user's own notes when there are some, for Character.draw!.
  # The look's style is added later by Ai::ImageGenerator, so it's left out. One gpt-4o-mini call,
  # about $0.0002.
  class CharacterDescriber
    MAX_WORDS = 60
    # The reply when the name is the Prophet or one of his Companions, who are never drawn.
    REFUSAL = "NO".freeze

    SYSTEM_PROMPT = <<~PROMPT.freeze
      You describe a character for an AI image model that will draw a reference portrait of them. Write
      how the person looks in plain English, at most #{MAX_WORDS} words, as one or two sentences.

      - Cover age, face, hair, build and clothes, with one or two details that make them easy to
        recognise again (glasses, a scar, a scarf, a ring).
      - Take hints from the name: a role or title (captain, nurse, king), an era, a place or a culture,
        and keep to them. Where the name gives no hint, choose freely.
      - When the user gives notes, keep everything in them and only fill in what's missing.
      - The person is made up. If the name belongs to a real, famous person, describe an unnamed person
        in a similar role and era instead, not that person.
      - If the name is the Prophet Muhammad or one of his Companions, reply with #{REFUSAL} only.
      - Only what a camera can see: no pose, background, story, personality or feelings ("warm",
        "kind", "a nurturing presence"), and no art style. No text or logos.

      Start with the person ("A woman in her thirties...", "An elderly man..."), never with their name,
      and never use the name anywhere. Reply with the description only: no title, quotes or notes.
    PROMPT

    Result = Data.define(:description, :provider, :model, :cost_usd)
    Refused = Class.new(Ai::Error)

    def initialize(generator: Ai::TextGenerator.new)
      @generator = generator
    end

    # Raises Refused for a figure who is never drawn.
    def call(name:, notes: nil)
      parts = [ "Name: #{name.to_s.squish.presence || "none"}", ("Notes: #{notes.squish}" if notes.present?) ].compact
      result = @generator.call(system_prompt: SYSTEM_PROMPT, user_prompt: parts.join("\n"), temperature: 0.8)
      text = result.text.strip.delete_prefix('"').delete_suffix('"').strip
      raise Refused, "This figure is never drawn." if text.delete(".").casecmp?(REFUSAL)

      Result.new(description: text.truncate(Character::MAX_DESCRIPTION, separator: " "), provider: result.provider,
                 model: result.model, cost_usd: result.cost_usd)
    end
  end
end
