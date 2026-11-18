# "Create video": researches and writes the script, lays it out as storyboard scenes, finds and
# checks a picture for each, and starts AI images (up to the limit picked on the form, at most
# MAX_AI_IMAGES, paid in credits) where no real picture fits, then the extras asked for: an AI video
# hook for scene 1 and an AI thumbnail. The user then edits the storyboard before the voice is made.
# Progress is kept in settings["production"] and shown on the storyboard page.
class ProduceVideoJob < ApplicationJob
  queue_as :default

  # Enough for a topic with few free pictures (a film, a sports star): at about $0.013 an image, 15 cost
  # about $0.19, within the $0.50 run budget.
  MAX_AI_IMAGES = 15
  FAILED = "Creating the video failed. Try again.".freeze
  # The AI provider account (not the user's credits) has run out, so trying again now won't help.
  OUT_OF_CREDITS = "The AI service is out of credit, so the video couldn't be made. Try again later.".freeze

  def perform(project)
    advance(project, "writing")
    ScriptWriter.new.write(project)
    build_storyboard(project)

    advance(project, "pictures")
    FindSceneImagesJob.perform_now(project)

    advance(project, "ai_images")
    note = [ story_note(project), start_ai_images(project), project.start_ai_hook!, project.start_ai_thumbnail! ].compact.join(" ").presence

    project.update!(status: :script_ready, settings: project.settings.merge("production" => { "step" => "done", "note" => note }.compact))
  rescue StandardError => e
    Rails.logger.error("Creating the video failed for project #{project.id}: #{e.class}: #{e.message}")
    error = e.is_a?(Ai::OutOfCredits) ? OUT_OF_CREDITS : FAILED
    project.update!(settings: project.settings.merge("production" => { "step" => "failed", "error" => error }))
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ project, :scenes ])
  end

  private
    def advance(project, step)
      project.update!(settings: project.settings.merge("production" => { "step" => step }))
      Turbo::StreamsChannel.broadcast_refresh_to([ project, :scenes ])
    end

    # The script's paragraphs become the scenes, timed from their words until the voice exists.
    # A new storyboard needs a new voice, so the old one is no longer confirmed.
    def build_storyboard(project)
      Scene.transaction do
        project.scenes.destroy_all
        StoryboardScenes.new(project.latest_script.body).scenes.each do |scene|
          project.scenes.create!(position: scene.position, text: scene.text, start_ms: scene.start_ms,
                                 duration_ms: scene.duration_ms, search_query: Scene.query_for(scene.text))
        end
        project.voice_track&.update!(confirmed_at: nil)
        project.update!(settings: project.settings.merge("storyboard" => true).except("scene_key"))
      end
    end

    # Tells the user when the research found no reliable source for the brief's own story, so they
    # know the script tells it as a story rather than as fact.
    def story_note(project)
      check = project.settings.dig("research", "story_check")
      return unless check.is_a?(Hash) && check["status"] == "unverified"

      "The story in your brief couldn't be verified, so the script tells it as a story, not as fact. #{check["note"]}".strip
    end

    # AI images for the scenes no real picture fits, hook scenes first, up to the video's limit and
    # while the user's credits last. Scene 1 is skipped when an AI video hook will replace it.
    # Returns a note for the user when some were left for later.
    def start_ai_images(project)
      scenes = project.scenes.reload
      waiting = scenes.select(&:ai_suggested?)
      waiting -= [ scenes.first ] if project.ai_hook && scenes.first&.depiction == "normal"
      limit = [ project.ai_image_limit, MAX_AI_IMAGES ].min
      started = 0
      waiting.first(limit).each do |scene|
        started += 1 if scene.start_ai_image!(project.user, scene.suggested_ai_prompt)
      rescue User::InsufficientCredits
        break
      end

      left = waiting.size - started
      return if left.zero?

      verb = left == 1 ? "still needs" : "still need"
      reason = if started < [ waiting.size, limit ].min then " (not enough credits)"
      elsif limit < waiting.size then " (over this video's AI image limit)"
      end
      "#{ActionController::Base.helpers.pluralize(left, "scene")} #{verb} an AI image#{reason}."
    end
end
