module Ai
  # AI Enhance on Video studio and film shots: turns a user's short idea into one detailed shot
  # description that a video model follows well (what moves, how the camera moves, the light and the
  # setting). On a film shot it can also write the scene from the shot's narration alone, and keeps
  # on from the shot before. The look's style text and the safety rules are added later by
  # Ai::VideoGenerator, so they're left out here. One gpt-4o-mini call, about $0.0002.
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
      - People the user named, real or famous ones included, keep their name and the look the idea
        gives. Anyone else is an ordinary person; keep every word the idea gives on how they look (sex,
        age, ethnicity, skin colour).
      - The Prophet Muhammad, any other prophet, or his Companions are never shown at all, not even
        from behind: show the place, the landscape, objects or unnamed crowds at a distance instead.
        An Islamic saint (wali) is never shown with a face: from behind, in silhouette or far away.
      - No text, captions, signs, logos or watermarks. No graphic violence, blood or injuries.
      - Don't describe the visual style (photo, painting, vintage); it is added separately.
      - When the clip starts from a picture, describe only the motion and the camera, not what the
        picture already shows.
      - When a narration line is given, the clip plays while a voice says it. Show what the line is
        about as something a camera can film: who or what, where, what moves. Abstract words (courage,
        history, a decision) become a concrete moment. Never put the narration's words on screen.
      - When the shot before is given, keep the same people, clothing, place and light unless the
        idea or narration moves on, so the two clips cut together.

      Reply with the shot description only: no title, quotes or notes.
    PROMPT

    Result = Data.define(:prompt, :provider, :model, :cost_usd)

    def initialize(generator: Ai::TextGenerator.new)
      @generator = generator
    end

    # prompt may be blank when a narration line is given: the scene is then written from it.
    def call(prompt:, duration:, shape:, starts_from_picture: false, narration: nil, previous_scene: nil)
      details = [ "Clip length: #{duration} seconds.", "Shape: #{shape}.",
                  ("The clip starts from a picture the user chose." if starts_from_picture) ].compact
      parts = [ details.join(" "),
                ("Narration over this clip: #{narration.strip}" if narration.present?),
                ("The shot before: #{previous_scene.strip}" if previous_scene.present?),
                (prompt.present? ? "Idea: #{prompt.strip}" : "Idea: none yet; write the shot from the narration.") ].compact
      result = @generator.call(system_prompt: SYSTEM_PROMPT, user_prompt: parts.join("\n\n"), temperature: 0.7)
      text = result.text.strip.delete_prefix('"').delete_suffix('"').strip
      Result.new(prompt: text.truncate(Creation::MAX_VIDEO_PROMPT, separator: " "), provider: result.provider,
                 model: result.model, cost_usd: result.cost_usd)
    end
  end
end
