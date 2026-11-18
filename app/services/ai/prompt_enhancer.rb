module Ai
  # AI Enhance on Video studio: turns a user's short idea into one detailed shot description that a
  # video model follows well (what moves, how the camera moves, the light and the setting). The
  # look's style text and the safety rules are added later by Ai::VideoGenerator, so they're left
  # out here. One gpt-4o-mini call, about $0.0002.
  class PromptEnhancer
    MAX_WORDS = 90

    SYSTEM_PROMPT = <<~PROMPT.freeze
      You write prompts for an AI video model that makes one short clip. Rewrite the user's idea as one
      detailed shot description in plain English, at most #{MAX_WORDS} words, in present tense.

      - Keep the user's subject, place, era and intent. Add only what makes the clip clearer: what moves
        and how, one camera movement (tracking, slow push-in, pan, crane, handheld), the light, the
        weather and the setting.
      - One continuous shot that fits the clip's length. No cuts, no scene list, no sound or dialogue
        notes.
      - People are ordinary, made-up people. Never name a real or famous person; if the user named one,
        describe an unnamed person in their role instead (for example "a young boxer" for a named one).
      - No text, captions, signs, logos or watermarks. No graphic violence, blood or injuries.
      - Don't describe the visual style (photo, painting, vintage); it is added separately.
      - When the clip starts from a picture, describe only the motion and the camera, not what the
        picture already shows.

      Reply with the shot description only: no title, quotes or notes.
    PROMPT

    Result = Data.define(:prompt, :provider, :model, :cost_usd)

    def initialize(generator: Ai::TextGenerator.new)
      @generator = generator
    end

    def call(prompt:, duration:, shape:, starts_from_picture: false)
      details = [ "Clip length: #{duration} seconds.", "Shape: #{shape}.",
                  ("The clip starts from a picture the user chose." if starts_from_picture) ].compact
      result = @generator.call(system_prompt: SYSTEM_PROMPT, user_prompt: "#{details.join(' ')}\n\nIdea: #{prompt.strip}",
                               temperature: 0.7)
      text = result.text.strip.delete_prefix('"').delete_suffix('"').strip
      Result.new(prompt: text.truncate(Creation::MAX_VIDEO_PROMPT, separator: " "), provider: result.provider,
                 model: result.model, cost_usd: result.cost_usd)
    end
  end
end
