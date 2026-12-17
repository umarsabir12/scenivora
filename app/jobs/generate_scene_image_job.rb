# Generates an AI image for one scene. Credits were charged when the user asked for it;
# they are refunded here if generation fails. Each picture is checked (Ai::AiPictureCheck) and made
# once more if it fails, told what to avoid; a picture that fails twice is kept, flagged on the
# storyboard ("ai_flagged") with what's wrong, for the user to remake or replace.
#
# Which model makes it, decided in code (no AI call): a scene that names a cast member goes to FLUX 3.1
# with their reference pictures, so they keep their face (CastPictures); every other scene to the look's
# usual generator (FLUX 3 klein on Runware), ten times cheaper and good enough for places, objects and
# strangers. The user can pick either for one scene (ENGINES) when making it again.
class GenerateSceneImageJob < ApplicationJob
  queue_as :default
  # The scene was deleted before the job ran, and its credits were given back then (Scene#refund_ai_image).
  discard_on ActiveJob::DeserializationError
  # Each scene's picture adds its time to the project's "ai_images" (Admin > Projects).
  around_perform { |job, run| job.arguments.first.project.time_step!("ai_images", add: true, &run) }

  TRIES = 2
  # "auto" as above; "fast" the look's usual generator with no cast pictures; "detailed" FLUX 3.1,
  # with cast pictures when the scene names the cast.
  ENGINES = %w[auto fast detailed].freeze

  # look: the look picked for this one scene, or nil for the video's. engine: one of ENGINES.
  def perform(scene, prompt, credits_charged, look = nil, engine = "auto")
    project = scene.project
    project.check_budget!("This AI image")
    style = scene.ai_style(look)
    selected_before = scene.selected_image
    result, problem = checked_picture(project, scene, prompt, style, engine.presence_in(ENGINES) || "auto")

    label = Ai::ImageGenerator::PHOTO_LOOKS.include?(style) ? "AI generated" : "AI illustration"
    image = scene.images.build(provider: SceneImage::AI_PROVIDER, credit: label, license: label, prompt: prompt)
    extension = Rack::Mime::MIME_TYPES.invert.fetch(result.content_type, ".png")
    image.file.attach(io: StringIO.new(result.image), filename: "scene-#{scene.id}-ai#{extension}",
                      content_type: result.content_type)
    image.save!
    project.merge_settings!({ "ai_images" => true })

    # A picture the user picked meanwhile stays picked; the AI one waits in the swap panel.
    unless image.select_unless_changed!(selected_before)
      return scene.update!(ai_status: nil, ai_error: nil, ai_credits: 0, media_note: SceneImage::READY_IN_PANEL)
    end

    note = "The AI picture check found: #{problem}. Make it again, or pick another picture." if problem
    scene.update!(ai_status: nil, ai_error: nil, ai_credits: 0, search_error: nil, media_check: problem ? "ai_flagged" : "ai",
                  media_note: note)
  rescue StandardError => e
    Rails.logger.error("AI image failed for scene #{scene.id}: #{e.class}: #{e.message}")
    fail!(scene, credits_charged, e)
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ scene.project, :scenes ])
  end

  private
    # Gives the credits back and marks the image failed, only if the scene is still "generating": whoever
    # moves it off that state refunds, once. A scene deleted meanwhile was refunded when it went.
    def fail!(scene, credits, error)
      Scene.transaction do
        scene.lock!
        next unless scene.ai_generating?

        scene.project.user.grant_credits!(credits, reason: "ai_image_refund", project: scene.project)
        scene.update!(ai_status: "failed", ai_error: error.is_a?(Ai::Error) ? Ai::Error.for_user(error.message) : "Image generation failed.", ai_credits: 0)
      end
    rescue ActiveRecord::RecordNotFound
      Rails.logger.info("Scene #{scene.id} was deleted while its AI image was made; it was refunded then")
    end

    # [the picture, nil] once one passes the check, else [the last one, what's wrong with it].
    def checked_picture(project, scene, prompt, style, engine)
      references = engine == "fast" ? [] : CastPictures.new(project).references_for(scene.cast_in(prompt), style)
      detailed = engine == "detailed" || references.any?
      attempt = prompt
      TRIES.times do |try|
        result = picture(project, scene, attempt, style, detailed ? references : nil, real_person: scene.shows_real_person?(prompt))
        project.api_usages.create!(provider: result.provider, operation: "ai_image", units: 1, cost_usd: result.cost_usd)
        problem = problem_with(project, scene, result, prompt, style)
        return [ result, problem ] if problem.nil? || try == TRIES - 1

        attempt = "#{prompt} Avoid: #{problem}."
      end
    end

    # references: the cast pictures for FLUX 3.1, or nil for the look's usual generator. When FLUX 3.1
    # fails (its moderation, a busy provider), the scene is made the usual way rather than not at all.
    def picture(project, scene, prompt, style, references, real_person:)
      options = { prompt: prompt, style: style, real_person: real_person, custom_style: project.custom_look,
                  size: project.short? ? "1024x1536" : Ai::ImageGenerator::SIZE }
      return Ai::ImageGenerator.for_style(style).call(**options) unless references

      begin
        CastPictures.generator.call(**options, references: references)
      rescue Ai::OutOfCredits
        raise
      rescue Ai::Error => e
        Rails.logger.warn("FLUX 3.1 failed for scene #{scene.id}, made the usual way: #{e.message}")
        Ai::ImageGenerator.for_style(style).call(**options)
      end
    end

    # What the check found wrong, or nil. A check that can't run lets the picture through, as before
    # the check existed.
    def problem_with(project, scene, result, prompt, style)
      check = Ai::AiPictureCheck.new.call(jpeg: preview(result), narration: scene.text, period: scene.period_for(prompt), look: style,
                                          shot: prompt, people: scene.people_notes(prompt), fiction: scene.fiction?)
      project.api_usages.create!(provider: Ai::TextGenerator::PROVIDER, operation: "ai_image_check",
                                 units: check.total_tokens, cost_usd: check.cost_usd)
      check.problem.presence unless check.ok
    rescue Ai::OutOfCredits
      raise
    rescue Ai::Error, Media::Ffmpeg::Error => e
      Rails.logger.warn("AI picture check failed for scene #{scene.id}: #{e.message}")
      nil
    end

    def preview(result)
      Dir.mktmpdir("ai-check") do |dir|
        source = File.join(dir, "source#{Rack::Mime::MIME_TYPES.invert.fetch(result.content_type, ".png")}")
        File.binwrite(source, result.image)
        File.binread(Media::Ffmpeg.new.jpeg_preview(source, File.join(dir, "preview.jpg")))
      end
    end
end
