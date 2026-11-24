require "test_helper"

class UploadToYoutubeJobTest < ActiveJob::TestCase
  class FakeUploader
    def initialize(error: nil) = @error = error

    def call(channel:, project:, publish_at:, synthetic:)
      raise @error if @error

      Youtube::Uploader::Result.new(video_id: "vid123", thumbnail: nil)
    end
  end

  setup do
    @project = project_with_approved_scenes(status: "rendered")
    @channel = users(:one).youtube_channels.create!(channel_id: "UC1", title: "Great Men Stories", refresh_token: "rt")
    @project.merge_settings!({ "youtube_upload" => { "status" => "uploading", "channel" => "Great Men Stories" } })
  end

  test "records the uploaded video" do
    with_stubbed_new(Youtube::Uploader, FakeUploader.new) { UploadToYoutubeJob.perform_now(@project, @channel) }

    assert_equal({ "status" => "done", "channel" => "Great Men Stories", "video_id" => "vid123" }, @project.reload.settings["youtube_upload"])
  end

  test "a refused upload keeps Google's reason" do
    with_stubbed_new(Youtube::Uploader, FakeUploader.new(error: Youtube::Error.new("Google refused the upload: quotaExceeded"))) do
      UploadToYoutubeJob.perform_now(@project, @channel)
    end

    upload = @project.reload.settings["youtube_upload"]
    assert_equal "failed", upload["status"]
    assert_equal "Google refused the upload: quotaExceeded", upload["error"]
  end
end
