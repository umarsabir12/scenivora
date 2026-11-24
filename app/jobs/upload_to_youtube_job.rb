# Uploads a rendered project to one of the user's connected YouTube channels (Youtube::Uploader),
# private or scheduled. Progress is kept in settings["youtube_upload"] and shown on Publish.
class UploadToYoutubeJob < ApplicationJob
  queue_as :default

  FAILED = "The upload failed. Try again, or download the video and upload it yourself.".freeze

  def perform(project, channel, publish_at = nil, synthetic = false)
    publish_at = Time.zone.parse(publish_at) if publish_at.is_a?(String)
    result = Youtube::Uploader.new.call(channel: channel, project: project, publish_at: publish_at, synthetic: synthetic)
    record(project, "status" => "done", "video_id" => result.video_id, "note" => result.thumbnail)
  rescue StandardError => e
    Rails.logger.error("YouTube upload failed for project #{project.id}: #{e.class}: #{e.message}")
    record(project, "status" => "failed", "error" => e.is_a?(Youtube::Error) ? e.message : FAILED)
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ project, :publish ])
  end

  private
    def record(project, changes)
      upload = project.reload.settings["youtube_upload"].to_h.except("error", "note")
      project.merge_settings!({ "youtube_upload" => upload.merge(changes).compact })
    end
end
