# Generates an AI image for one scene. Credits were charged when the user asked for it;
# they are refunded here if generation fails.
class GenerateSceneImageJob < ApplicationJob
  queue_as :default
  # Each scene's picture adds its time to the project's "ai_images" (Admin > Projects).
  around_perform { |job, run| job.arguments.first.project.time_step!("ai_images", add: true, &run) }

  # look: the look picked for this one scene, or nil for the video's.
  def perform(scene, prompt, credits_charged, look = nil)
    project = scene.project
    style = scene.ai_style(look)
    result = Ai::ImageGenerator.new.call(prompt: prompt, style: style, real_person: scene.real_person?,
                                         custom_style: project.custom_look, size: project.short? ? "1024x1536" : Ai::ImageGenerator::SIZE)

    label = Ai::ImageGenerator::PHOTO_LOOKS.include?(style) ? "AI generated" : "AI illustration"
    image = scene.images.build(provider: SceneImage::AI_PROVIDER, credit: label, license: label, prompt: prompt)
    extension = Rack::Mime::MIME_TYPES.invert.fetch(result.content_type, ".png")
    image.file.attach(io: StringIO.new(result.image), filename: "scene-#{scene.id}-ai#{extension}",
                      content_type: result.content_type)
    image.save!
    image.select!

    project.api_usages.create!(provider: result.provider, operation: "ai_image", units: 1, cost_usd: result.cost_usd)
    project.merge_settings!({ "ai_images" => true })
    scene.update!(ai_status: nil, ai_error: nil, search_error: nil, media_check: "ai", media_note: nil)
  rescue StandardError => e
    Rails.logger.error("AI image failed for scene #{scene.id}: #{e.class}: #{e.message}")
    scene.project.user.grant_credits!(credits_charged, reason: "ai_image_refund", project: scene.project)
    scene.update!(ai_status: "failed", ai_error: e.is_a?(Ai::Error) ? e.message : "Image generation failed.")
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ scene.project, :scenes ])
  end
end
