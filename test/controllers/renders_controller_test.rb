require "test_helper"

class RendersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @project = project_with_approved_scenes(@user, status: "media_ready")
    sign_in @user
  end

  test "rendering needs the voice confirmed" do
    @project.update!(settings: { "storyboard" => true }, status: "scenes_ready")

    get project_render_url(@project)

    assert_redirected_to project_voice_url(@project)
  end

  test "music can be picked on the render page once the voice is confirmed" do
    @project.update!(status: "scenes_ready")

    get project_render_url(@project)

    assert_response :success
    assert_select "h2", text: "Background music"
    assert_select "form[action=?]", upload_project_music_path(@project)
  end

  test "rendering waits while a music track is still being prepared" do
    @project.create_music_track!(title: "Loading", source_url: "https://upload.wikimedia.org/a.ogg")

    assert_no_enqueued_jobs { post project_render_url(@project) }

    assert_redirected_to project_render_url(@project)
    assert_equal "Wait until the music track is ready, or remove it.", flash[:alert]
    assert @project.reload.media_ready?
  end

  test "shows a summary and the render button" do
    get project_render_url(@project)

    assert_response :success
    assert_select "dd", text: /Sarah/
    assert_select "dd", text: "2 scenes"
    assert_select "dd", text: "None"
    assert_select "form[action=?] button[type=submit]", project_render_path(@project), text: /Render video/
    assert_select "input[type=checkbox][name=captions][checked]"
  end

  test "starting a render marks the project and queues the job once" do
    assert_enqueued_with(job: RenderVideoJob) { post project_render_url(@project) }
    assert @project.reload.rendering?

    assert_no_enqueued_jobs { post project_render_url(@project) }
  end

  test "while rendering, progress shows instead of the button" do
    @project.update!(status: "rendering")

    get project_render_url(@project)

    assert_select "#render_progress[role=status]"
    assert_select "form[action=?]", project_render_path(@project), count: 0
  end

  test "while rendering, the chosen music shows but can't be changed" do
    ready_music_track(@project)
    @project.update!(status: "rendering")

    get project_render_url(@project)

    assert_select "#music-heading"
    assert_match "Calm piano", response.body
    assert_select "form[action=?]", project_music_path(@project), count: 0
    assert_select "form[action=?]", upload_project_music_path(@project), count: 0
  end

  test "the page has music, render and publish, in that order, with no music search" do
    get project_render_url(@project)

    headings = css_select("h2").map { |h| h.text.squish }
    assert_equal [ "Background music", "01 — Render video", "02 — Result" ], headings
    assert_select "input[name=q]", count: 0
    assert_select "#publish-heading ~ *", text: /Render the video first/
  end

  test "a rendered video plays, with a link on to Publish and a re-render button; the details stay on Publish" do
    attach_rendered_video(@project)

    get project_render_url(@project)

    assert_select "video[controls]"
    assert_select "a[href=?]", project_publish_path(@project), text: "Go to Publish →"
    assert_select "#details-heading", count: 0
    assert_select "a", text: "Download MP4 · 1080p", count: 0
    assert_select "form[action=?] button[type=submit]", project_render_path(@project), text: /Re-render/
  end

  test "a render error is shown" do
    @project.update!(render_error: "ffmpeg failed: bad image")

    get project_render_url(@project)

    assert_select "[role=alert]", text: "ffmpeg failed: bad image"
  end

  test "the captions choice is saved when a render starts" do
    post project_render_url(@project), params: { captions: "0" }

    assert_equal false, @project.reload.settings["captions"]
    assert_not @project.captions_enabled?
  end

  test "saving YouTube details from the render page comes back to it" do
    attach_rendered_video(@project)

    patch project_publish_url(@project), params: { project: { yt_title: "Tides", yt_description: "", yt_tags: "", yt_category: "" } },
                                         headers: { "Referer" => project_render_url(@project) }

    assert_redirected_to project_render_url(@project)
    assert_equal "Tides", @project.reload.yt_title
  end

  test "once rendered, the music card is hidden until Change is clicked" do
    attach_rendered_video(@project)

    get project_render_url(@project)
    assert_select "#music-heading", count: 0
    assert_select "a[href=?]", project_render_path(@project, music: 1), text: "Change"

    get project_render_url(@project, music: 1)
    assert_select "#music-heading"
    assert_select "a", text: "Change", count: 0
  end

  test "the music card opened with Change has Done to hide it again" do
    attach_rendered_video(@project)

    get project_render_url(@project, music: 1)

    assert_select "a[href=?]", project_render_path(@project), text: "Done"
  end

  test "during a re-render the current video stays on the page" do
    attach_rendered_video(@project)
    @project.update!(status: "rendering")

    get project_render_url(@project)

    assert_select "video[controls]"
    assert_select "[role=status]", text: /Re-rendering/
  end
  test "after a render, the narrator can be changed on Render, and Re-render makes the new narration first" do
    @project.update!(settings: @project.settings.merge("storyboard" => true))
    attach_rendered_video(@project)

    get project_render_url(@project)
    assert_select "button[data-action='modal#open']", text: "Change"
    assert_select "form[action=?] input[name=return_to][value=render]", narrator_project_scenes_path(@project), count: Ai::SpeechGenerator::VOICES.size - 1

    patch narrator_project_scenes_url(@project), params: { voice_name: "puck", return_to: "render" }
    assert_redirected_to project_render_url(@project)
    assert_equal "Puck will narrate your video. Re-render to make the new narration.", flash[:notice]

    get project_render_url(@project)
    assert_select "dd", text: /Sarah → Puck/
    assert_select "form[action=?][data-turbo-confirm*='narration again in Puck'] button", project_render_path(@project), text: /Re-render with Puck/

    assert_enqueued_with(job: FinishVideoJob, args: [ @project ]) { post project_render_url(@project), params: { captions: "1" } }
    assert_no_enqueued_jobs(only: RenderVideoJob)
    assert_redirected_to project_scenes_url(@project)
    assert_equal "voice", @project.reload.settings.dig("finish", "step")
    assert @project.captions_enabled?
  end

  test "picking the same voice again on Render changes nothing to make" do
    @project.update!(settings: @project.settings.merge("storyboard" => true))
    attach_rendered_video(@project)

    patch narrator_project_scenes_url(@project), params: { voice_name: "sarah", return_to: "render" }
    assert_equal "Sarah will narrate your video.", flash[:notice]
    assert_not @project.reload.voice_change_pending?
    assert_enqueued_with(job: RenderVideoJob) { post project_render_url(@project) }
  end
end
