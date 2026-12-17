# The optional AI thumbnail, asked for on the Publish step: one 16:9 image in the video's look, made
# from its YouTube title, with no text (the user adds the title in their own editor). Credits were
# charged when it was queued and are refunded if it fails.
class GenerateThumbnailJob < ApplicationJob
  queue_as :default
  around_perform { |job, run| job.arguments.first.time_step!("thumbnail", &run) }

  def perform(project, credits)
    project.check_budget!("The AI thumbnail")
    first = project.scenes.first
    title = project.yt_title.presence || project.title
    prompt = "A striking YouTube thumbnail for a documentary titled \"#{title}\": one bold, dramatic focal point, " \
             "strong contrast and light, uncluttered, with open space on one side. #{first&.suggested_ai_prompt}"
    real_person = project.scenes.any?(&:real_person?)
    style = project.scenes.map(&:depiction).find { |rule| rule != "normal" } || project.image_look
    result = Ai::ImageGenerator.for_style(style).call(prompt: prompt, style: style, real_person: real_person, custom_style: project.custom_look)
    project.api_usages.create!(provider: result.provider, operation: "ai_thumbnail", units: 1, cost_usd: result.cost_usd)

    Dir.mktmpdir("thumbnail-#{project.id}") do |dir|
      source = File.join(dir, "source#{Rack::Mime::MIME_TYPES.invert.fetch(result.content_type, ".png")}")
      File.binwrite(source, result.image)
      path = Media::Ffmpeg.new.cover_image(source, File.join(dir, "thumbnail.jpg"))
      project.ai_thumbnail_image.attach(io: File.open(path, "rb"), filename: "#{project.title.parameterize.first(60)}-ai-thumbnail.jpg",
                                  content_type: "image/jpeg")
    end
    project.merge_settings!({ "thumbnail" => { "status" => "done" } })
  rescue StandardError => e
    Rails.logger.error("AI thumbnail failed for project #{project.id}: #{e.class}: #{e.message}")
    project.user.grant_credits!(credits, reason: "ai_thumbnail_refund", project: project)
    project.merge_settings!({ "thumbnail" => { "status" => "failed" } })
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ project, :scenes ])
    Turbo::StreamsChannel.broadcast_refresh_to([ project, :publish ])
  end
end
