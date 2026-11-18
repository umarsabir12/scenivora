# The optional AI video hook: a short clip in a painted look (by default) that replaces scene 1's
# picture, so the video opens with movement. Made from text, never by animating an archive photo, so
# a real person's picture is never turned into footage of them; when the scene is about a real
# person, faces stay turned away. AI Enhance first turns the scene's plan into a shot with motion.
# Credits were charged when it was queued and are refunded if it fails.
class GenerateHookJob < ApplicationJob
  queue_as :default

  def perform(project, engine_key, seconds, quality, credits)
    scene = project.scenes.first
    engine = CreationModels.find("video", engine_key)
    raise Ai::Error, "Unknown video engine #{engine_key}" unless scene && engine

    shot = Ai::PromptEnhancer.new.call(prompt: scene.suggested_ai_prompt, duration: seconds, shape: "landscape")
    project.api_usages.create!(provider: shot.provider, operation: "enhance_prompt", units: 1, cost_usd: shot.cost_usd)
    clip = Ai::VideoGenerator.new(spec: engine).call(prompt: shot.prompt, style: project.ai_hook_look, shape: "landscape",
                                                     duration: seconds, resolution: quality, sound: false,
                                                     real_person: scene.real_person?)
    project.api_usages.create!(provider: clip.provider, operation: "ai_hook", units: seconds, cost_usd: clip.cost_usd)

    replaced = scene.selected_image
    image = scene.images.build(provider: SceneImage::AI_PROVIDER, media_type: "video", credit: "AI video",
                               license: "AI video", prompt: shot.prompt, poster_url: poster_for(replaced))
    image.file.attach(io: StringIO.new(clip.video), filename: "scene-#{scene.id}-hook.mp4", content_type: clip.content_type)
    image.save!
    image.select!

    project.update!(settings: project.settings.merge("ai_images" => true, "hook" => { "status" => "done", "credits" => credits }))
  rescue StandardError => e
    Rails.logger.error("AI video hook failed for project #{project.id}: #{e.class}: #{e.message}")
    project.user.grant_credits!(credits, reason: "ai_hook_refund", project: project)
    project.update!(settings: project.settings.merge("hook" => { "status" => "failed",
                                                                 "error" => e.is_a?(Ai::Error) ? e.message : "The AI video hook failed." }))
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ project, :scenes ])
  end

  private
    # The picture the clip replaces, shown as its poster on the storyboard.
    def poster_for(image)
      return if image.nil?
      return image.poster_url if image.video?
      return Rails.application.routes.url_helpers.rails_blob_path(image.file, only_path: true) if image.stored_file?

      image.image_url
    end
end
