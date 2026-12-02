require "test_helper"

class YoutubeUploadsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    sign_in @user
    @project = project_with_approved_scenes(@user, status: "rendered")
    attach_rendered_video(@project)
    @channel = @user.youtube_channels.create!(channel_id: "UC1", title: "Great Men Stories", refresh_token: "rt")
  end

  test "Publish offers the upload to a connected channel, private or scheduled, never public" do
    get project_publish_url(@project)

    assert_select "form[action=?] select[name=channel_id] option", project_youtube_upload_path(@project), text: "Great Men Stories"
    assert_select "input[type=radio][name=privacy][value=private][checked]"
    assert_select "input[type=radio][name=privacy][value=scheduled]"
    assert_select "input[name=privacy][value=public]", 0
    assert_select "input[type=checkbox][name=synthetic]:not([checked])"
  end

  test "a video with AI pictures or an AI clip starts with altered or synthetic content ticked" do
    @project.merge_settings!({ "ai_images" => true })
    get project_publish_url(@project)
    assert_select "input[type=checkbox][name=synthetic][checked]"
    assert_select "span", text: /Ticked because this video uses AI pictures or an AI clip/

    @project.merge_settings!({ "hook" => { "status" => "done" } }, remove: [ "ai_images" ])
    get project_publish_url(@project)
    assert_select "input[type=checkbox][name=synthetic][checked]"
  end

  test "a video already on YouTube is uploaded again only when the user confirms a second copy" do
    @project.merge_settings!({ "youtube_upload" => { "status" => "done", "channel" => "Great Men Stories", "video_id" => "vid123" } })

    assert_no_enqueued_jobs(only: UploadToYoutubeJob) do
      post project_youtube_upload_url(@project), params: { channel_id: @channel.id, privacy: "private" }
    end
    assert_redirected_to project_publish_url(@project)
    assert_match "already on YouTube", flash[:alert]

    assert_enqueued_jobs 1, only: UploadToYoutubeJob do
      post project_youtube_upload_url(@project), params: { channel_id: @channel.id, privacy: "private", again: "1" }
    end

    @project.merge_settings!({ "youtube_upload" => { "status" => "done", "channel" => "Great Men Stories", "video_id" => "vid123" } })
    get project_publish_url(@project)
    assert_select "form[action=?] input[type=hidden][name=again][value='1']", project_youtube_upload_path(@project)
    assert_select "form[data-turbo-confirm*='studio.youtube.com/video/vid123'][data-turbo-confirm*='Upload a second copy?']"
  end

  test "with no channel connected, Publish links to connecting one" do
    @channel.destroy!
    get project_publish_url(@project)

    assert_select "a[href=?]", youtube_channels_path, text: /Connect YouTube/
    assert_select "form[action=?]", project_youtube_upload_path(@project), 0
  end

  test "uploading queues the job as private and shows its progress" do
    assert_enqueued_with(job: UploadToYoutubeJob, args: [ @project, @channel, nil, false ]) do
      post project_youtube_upload_url(@project), params: { channel_id: @channel.id, privacy: "private" }
    end
    assert_redirected_to project_publish_url(@project)
    assert_equal "uploading", @project.reload.settings.dig("youtube_upload", "status")

    get project_publish_url(@project)
    assert_select "[role=status]", text: /Uploading to Great Men Stories/
    assert_no_enqueued_jobs(only: UploadToYoutubeJob) { post project_youtube_upload_url(@project), params: { channel_id: @channel.id, privacy: "private" } }
  end

  test "a scheduled upload needs a time at least 15 minutes ahead, sent as UTC" do
    post project_youtube_upload_url(@project), params: { channel_id: @channel.id, privacy: "scheduled", publish_at_utc: 5.minutes.from_now.utc.iso8601 }
    assert_equal "Choose a publish time at least 15 minutes from now.", flash[:alert]

    time = 2.days.from_now.utc.change(sec: 0)
    assert_enqueued_with(job: UploadToYoutubeJob, args: [ @project, @channel, time.iso8601, true ]) do
      post project_youtube_upload_url(@project), params: { channel_id: @channel.id, privacy: "scheduled", publish_at_utc: time.iso8601, synthetic: "1" }
    end
  end

  test "another user's channel, or a video not rendered yet, can't be uploaded" do
    other = users(:two).youtube_channels.create!(channel_id: "UC2", title: "Someone else", refresh_token: "rt")
    assert_no_enqueued_jobs(only: UploadToYoutubeJob) { post project_youtube_upload_url(@project), params: { channel_id: other.id, privacy: "private" } }
    assert_equal "Choose a connected channel.", flash[:alert]

    @project.update!(status: "media_ready")
    post project_youtube_upload_url(@project), params: { channel_id: @channel.id, privacy: "private" }
    assert_redirected_to project_render_url(@project)
  end
end
