require "test_helper"

class ScenesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @project = @user.projects.create!(prompt: "How tides work", tone: "documentary", target_length_minutes: 4)
    @project.scripts.create!(body: "Tides follow the moon.", version: 1)
    @project.script_ready!
    sign_in @user
  end

  def confirmed_track
    track = @project.create_voice_track!(kind: "voice", voice_name: "sarah", speed: 1.0, duration_ms: 60_000,
      script_digest: @project.latest_script.digest, confirmed_at: Time.current)
    track.file.attach(io: StringIO.new("mp3"), filename: "n.mp3", content_type: "audio/mpeg")
    track.update!(status: "ready")
    track
  end

  def storyboard!(step: nil)
    settings = { "storyboard" => true }
    settings["production"] = { "step" => step } if step
    @project.update!(settings: settings)
    @project.scenes.create!(position: 1, text: "HMS Calypso reached Corfu.", start_ms: 0, duration_ms: 2_000)
  end

  test "Finish my video waits for a voice; the Voice pop-up lists every voice to hear and pick" do
    storyboard!.images.create!(provider: "wikimedia_commons", image_url: "https://img.example/a.jpg", credit: "Jane",
                                license: "CC0", selected: true)

    get project_scenes_url(@project)
    assert_select "form[action=?] button[disabled]", finish_project_scenes_path(@project), text: /Finish my video/
    assert_select "button[data-action='modal#open']", text: /Choose a voice/
    assert_select "dialog[data-modal-target=dialog]" do
      assert_select "li", Ai::SpeechGenerator::VOICES.size
      assert_select "button[data-src='/voice_samples/michael.mp3']"
      assert_select "form[action=?] input[name=voice_name][value=bella]", narrator_project_scenes_path(@project)
    end
    assert_select "form[action=?]", approve_project_scenes_path(@project), 0
    assert_no_enqueued_jobs(only: FinishVideoJob) { post finish_project_scenes_url(@project) }
    assert_equal "Choose a voice first.", flash[:alert]

    patch narrator_project_scenes_url(@project), params: { voice_name: "bella" }
    assert_redirected_to project_scenes_url(@project)
    assert_equal "bella", @project.reload.voice_name
    get project_scenes_url(@project)
    assert_select "form[action=?] button:not([disabled])", finish_project_scenes_path(@project), text: /Finish my video/
    assert_select "button[data-action='modal#open']", text: /Bella/

    assert_enqueued_with(job: FinishVideoJob) { post finish_project_scenes_url(@project) }
    @project.reload
    assert @project.scenes_ready?
    assert @project.finishing?
    get project_scenes_url(@project)
    assert_select "h2", text: "Finishing your video"
    assert_select "li", text: /Making the narration in the Bella voice \(current\)/
  end

  test "a storyboard project's steps are Storyboard, Render and Publish, with no Voice step" do
    storyboard!(step: "done")

    get project_scenes_url(@project)

    assert_select "nav[aria-label='Production steps'] li", 3
    assert_select "nav[aria-label='Production steps'] li", text: /Voice/, count: 0
  end

  test "an unknown voice is refused, and the voice can't change while the video renders" do
    storyboard!
    patch narrator_project_scenes_url(@project), params: { voice_name: "robot" }
    assert_equal "Choose one of the voices.", flash[:alert]
    assert_nil @project.reload.voice_name

    @project.rendering!
    patch narrator_project_scenes_url(@project), params: { voice_name: "bella" }
    assert_nil @project.reload.voice_name
  end

  test "Finish my video waits for every scene to have a picture" do
    storyboard!

    assert_no_enqueued_jobs(only: FinishVideoJob) { post finish_project_scenes_url(@project) }
    assert_equal "1 scene still need an image.", flash[:alert]
  end

  test "after finishing, the storyboard says the video is ready, or why it failed" do
    storyboard!
    @project.update!(status: "rendered", settings: @project.settings.merge("finish" => { "step" => "done", "note" => "Narration only." }))
    get project_scenes_url(@project)
    assert_select "[role=status]", text: /Your video is ready\s+Narration only\./
    assert_select "a[href=?]", project_publish_path(@project), text: "Go to Publish →"
    assert_select "form[action=?] button", finish_project_scenes_path(@project), text: "Render again"
    assert_select "button", text: /Finish my video/, count: 0

    @project.update!(settings: @project.settings.merge("finish" => { "step" => "failed", "error" => "The render failed: disk full" }))
    get project_scenes_url(@project)
    assert_select "[role=alert]", text: /The render failed: disk full/
    assert_select "form[action=?] button", finish_project_scenes_path(@project), text: "Try again"
  end

  test "while the video is being made, the storyboard shows its progress" do
    storyboard!(step: "pictures")

    get project_scenes_url(@project)

    assert_response :success
    assert_select "h2", text: "Creating your video"
    assert_select "li", text: /Researching the topic and writing the script \(done\)/
    assert_select "li", text: /Finding and checking a picture for each scene \(current\)/
    assert_select "textarea", count: 0
  end

  test "a failed run offers to try again" do
    storyboard!(step: "failed")
    @project.update!(settings: @project.settings.merge("production" => { "step" => "failed", "error" => ProduceVideoJob::FAILED }))

    get project_scenes_url(@project)

    assert_select "[role=alert]", text: /Creating the video failed/
    assert_select "form[action=?]", rewrite_project_scenes_path(@project)
  end

  test "a run that stopped early shows which step failed, the brief, and a project's three steps" do
    @project.update!(settings: { "production" => { "step" => "failed", "error" => ProduceVideoJob::OUT_OF_CREDITS, "failed_at" => "pictures" } })

    get project_scenes_url(@project)

    assert_select "h2", text: "Your video stopped partway"
    assert_select "li", text: /Researching the topic and writing the script \(done\)/
    assert_select "li", text: /Finding and checking a picture for each scene \(failed\)/
    assert_select "li", text: /Starting AI images where no real picture fits \(waiting\)/
    assert_select "p", text: "How tides work"
    assert_select "nav[aria-label=?] li", "Production steps", count: 3
  end

  test "a ready storyboard has editable narration, a rewrite button and approve leads to the voice" do
    scene = storyboard!(step: "done")

    get project_scenes_url(@project)

    assert_select "textarea[name='scene[text]']", text: "HMS Calypso reached Corfu."
    assert_select "form[action=?]", rewrite_project_scenes_path(@project)

    scene.images.create!(provider: "wikipedia_article", image_url: "https://upload.wikimedia.org/c.jpg", credit: "x",
                         license: "Public domain", selected: true)
    post approve_project_scenes_url(@project)

    assert_redirected_to project_voice_url(@project)
    assert @project.reload.scenes_ready?
  end

  test "a storyboard with a scene still waiting for narration can't be approved" do
    scene = storyboard!(step: "done")
    scene.images.create!(provider: "wikipedia_article", image_url: "https://upload.wikimedia.org/c.jpg", credit: "x",
                         license: "Public domain", selected: true)
    empty = @project.scenes.create!(position: 2, text: "", start_ms: 2_000, duration_ms: 2_000)
    empty.images.create!(provider: "wikimedia_commons", image_url: "https://upload.wikimedia.org/d.jpg", credit: "x",
                         license: "CC0", selected: true)

    post approve_project_scenes_url(@project)

    assert_redirected_to project_scenes_url(@project, scene: empty.id)
    assert_equal "1 scene still needs narration.", flash[:alert]
    assert_not @project.reload.scenes_ready?
  end

  test "a storyboard card saves as you type, keeps scene actions in its menu and pictures in the side panel" do
    scene = storyboard!(step: "done")
    scene.images.create!(provider: "wikipedia_article", image_url: "https://upload.wikimedia.org/c.jpg", credit: "Archive",
                         license: "Public domain", selected: true, page_url: "https://commons.wikimedia.org/wiki/File:C.jpg")

    get project_scenes_url(@project)

    assert_select "[data-controller~='scene-autosave'][data-scene-autosave-url-value=?]", scene_path(scene, format: :json)
    assert_select "input[type=submit][value='Save text']", count: 0
    assert_select "a", text: "Swap image", count: 0
    assert_select "#scene_#{scene.id} p", text: /Credit:/, count: 0
    assert_select "#scene_#{scene.id} [data-controller=menu] [role=menu]" do
      assert_select "form[action=?] button", add_after_scene_path(scene), text: "Add scene after"
    end
    assert_select "#scene_#{scene.id} label", text: /Upload/, count: 0
    assert_select "#scene_#{scene.id} form[action=?]", scene_clear_image_path(scene), count: 0
    assert_select "#swap p", text: /In use: Archive/
    assert_select "#swap form[action=?] label", scene_images_path(scene), text: /Upload image/
    assert_select "#swap form[action=?] button", scene_clear_image_path(scene), text: "Remove image"
  end

  test "rewrite and approve wait while an AI image or the opening clip is being made" do
    scene = storyboard!(step: "done")
    scene.images.create!(provider: "wikimedia_commons", image_url: "https://img.example/a.jpg", credit: "x", license: "CC0", selected: true)
    scene.update!(ai_status: "generating")

    assert_no_enqueued_jobs(only: ProduceVideoJob) { post rewrite_project_scenes_url(@project) }
    assert_equal "Wait until the AI images and the opening clip still being made are ready.", flash[:alert]
    post approve_project_scenes_url(@project)
    assert_equal "Wait until the AI images and the opening clip still being made are ready.", flash[:alert]
    assert @project.reload.script_ready?, "not approved"

    scene.update!(ai_status: nil)
    @project.merge_settings!({ "hook" => { "status" => "generating" } })
    assert_no_enqueued_jobs(only: ProduceVideoJob) { post rewrite_project_scenes_url(@project) }
  end

  test "while the video renders, the storyboard's actions are refused" do
    storyboard!(step: "done")
    @project.rendering!

    assert_no_enqueued_jobs do
      post rewrite_project_scenes_url(@project)
      post finish_project_scenes_url(@project)
      post project_scenes_url(@project)
    end
    assert_equal "Wait until your video is finished.", flash[:alert]
    assert @project.reload.rendering?
  end

  test "Create video started twice at once makes one run" do
    storyboard!(step: "done")
    twin = Project.find(@project.id)

    assert_enqueued_jobs 1, only: ProduceVideoJob do
      @project.start_production!
      twin.start_production!
    end
  end

  test "rewrite starts a new run" do
    storyboard!(step: "done")

    assert_enqueued_with(job: ProduceVideoJob) { post rewrite_project_scenes_url(@project) }

    assert @project.reload.producing?
    assert_redirected_to project_scenes_url(@project)
  end

  test "before the voice is confirmed the create button is not shown" do
    get project_scenes_url(@project)

    assert_response :success
    assert_select "p", text: /Confirm the narration voice first/
    assert_select "form[action=?]", project_scenes_path(@project), count: 0
  end

  test "after confirmation the button says Create scene, with no cost shown" do
    confirmed_track

    get project_scenes_url(@project)

    assert_select "form[action=?] input[type=submit]", project_scenes_path(@project)
    assert_select "input[type=submit][value=?]", "Create scene"
    assert_no_match(/\$\d/, response.body)
    assert_select "input[type=radio][name=image_mode][value=real_first][checked]"
    assert_select "input[type=radio][name=image_mode][value=ai_all]"
  end

  test "create enqueues the image job and marks the project as searching" do
    confirmed_track

    assert_enqueued_with(job: FindSceneImagesJob, args: [ @project ]) do
      post project_scenes_url(@project)
    end

    assert_redirected_to project_scenes_url(@project)
    assert @project.reload.settings["scenes_searching"]
  end

  test "a second create while searching does not enqueue another job" do
    confirmed_track
    @project.update!(settings: { "scenes_searching" => true })

    assert_no_enqueued_jobs(only: FindSceneImagesJob) do
      post project_scenes_url(@project)
    end
  end

  test "create is refused until the voice is confirmed" do
    assert_no_enqueued_jobs do
      post project_scenes_url(@project)
    end

    assert_redirected_to project_voice_url(@project)
  end

  test "cards show the source, the side panel the credit and license, and an empty scene offers AI" do
    confirmed_track
    scene = @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000)
    scene.images.create!(provider: "wikimedia_commons", image_url: "https://img.example/a.jpg",
      page_url: "https://src.example/a", credit: "Jane", license: "CC BY 4.0", selected: true)

    get project_scenes_url(@project)

    assert_select "li", text: /Tides follow the moon/
    # Its source isn't tagged: every scene's picture comes from the same place.
    assert_select "li span", text: "Commons", count: 0
    assert_select "li span", text: "CC BY 4.0", count: 0
    assert_select "#swap p", text: /In use: Jane\s+· CC BY 4.0/
    assert_select "#swap a[href=?]", "https://src.example/a", text: "Jane"

    assert_select "nav[aria-label='Jump to a scene'] a[href=?] img[src=?]", "#scene_#{scene.id}", "https://img.example/a.jpg"
    assert_select "#swap nav[aria-label='Image sources'] a", 3
    assert_select "#swap", text: /Pixabay/, count: 0

    scene.images.destroy_all
    get project_scenes_url(@project)
    assert_select "li a", text: "Generate AI image"
  end

  test "a scene showing an AI picture or clip has only its AI badge, not the check it replaced" do
    confirmed_track
    scene = @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 5_000, media_check: "filler")
    clip = scene.images.build(provider: "ai", media_type: "video", credit: "AI video", license: "AI video", selected: true)
    clip.file.attach(io: StringIO.new("hook mp4"), filename: "hook.mp4", content_type: "video/mp4")
    clip.save!

    get project_scenes_url(@project)

    assert_select "li#scene_#{scene.id} span", text: "AI video"
    assert_select "li#scene_#{scene.id} span", text: "Filler", count: 0
  end

  test "another user's project cannot open or create scenes" do
    other = users(:two).projects.create!(prompt: "Someone else's video", tone: "casual", target_length_minutes: 3)

    get project_scenes_url(other)
    assert_response :not_found
  end

  test "another user's project cannot start scene creation" do
    other = users(:two).projects.create!(prompt: "Someone else's video", tone: "casual", target_length_minutes: 3)

    assert_no_enqueued_jobs do
      post project_scenes_url(other)
    end
    assert_response :not_found
  end

  test "a scene with a selected image shows its thumbnail" do
    confirmed_track
    scene = @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000)
    scene.images.create!(provider: "wikimedia_commons", image_url: "https://upload.wikimedia.org/a.jpg",
      page_url: "https://commons.wikimedia.org/wiki/File:A.jpg", credit: "Jane", license: "CC BY 4.0", selected: true)

    get project_scenes_url(@project)

    assert_select "img[src=?][alt=?]", "https://upload.wikimedia.org/a.jpg", "Image for scene 1"
  end

  test "the create button is hidden once scenes exist" do
    confirmed_track
    @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000)

    get project_scenes_url(@project)

    assert_select "form[action=?]", project_scenes_path(@project), count: 0
  end

  test "while images are being found, the page shows progress instead of the button" do
    confirmed_track
    @project.update!(settings: @project.settings.merge("scenes_searching" => true))

    get project_scenes_url(@project)

    assert_select "p[role=status]", text: /Finding images\.\.\./
    assert_select "form[action=?]", project_scenes_path(@project), count: 0
  end

  test "after a failed planning run, a Retry button replaces the hidden create button" do
    confirmed_track
    @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000,
      search_error: FindSceneImagesJob::PLANNING_FAILED)

    get project_scenes_url(@project)

    assert_select "form[action=?] button", project_scenes_path(@project), text: /\ARetry planning\z/
  end

  test "retry re-runs the job for scenes that already exist" do
    confirmed_track
    @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000,
      search_error: FindSceneImagesJob::PLANNING_FAILED)

    assert_enqueued_with(job: FindSceneImagesJob) do
      post project_scenes_url(@project)
    end
  end

  test "the swap panel shows the chosen scene's candidates, with the selected one marked" do
    confirmed_track
    first = @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 30_000)
    second = @project.scenes.create!(position: 2, text: "The sea rises twice a day.", start_ms: 30_000, duration_ms: 30_000)
    second.images.create!(provider: "wikimedia_commons", image_url: "https://img.example/b.jpg", credit: "Ann", license: "CC0", selected: true)
    second.images.create!(provider: "wikimedia_commons", image_url: "https://img.example/c.jpg", credit: "Bo", license: "CC0")

    get project_scenes_url(@project, scene: second.id)

    assert_select "#swap h2", text: "Picture · Scene 2"
    assert_select "#swap button[aria-pressed=true] img[src=?]", "https://img.example/b.jpg"
    assert_select "#swap button[aria-pressed=false] img[src=?]", "https://img.example/c.jpg"
    assert_select "li#scene_#{second.id}[aria-current=true]"
    assert_select "li#scene_#{first.id}[aria-current=false]"
  end

  test "approve is disabled while a scene has no image" do
    confirmed_track
    @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000)

    get project_scenes_url(@project)

    assert_select "button[disabled]", text: "Approve scenes & continue"
    assert_select "#swap button", text: /Approve/, count: 0
    assert_select "p", text: "1 scene still needs an image."
  end

  test "approving with a scene missing an image is refused" do
    confirmed_track
    scene = @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000)

    post approve_project_scenes_url(@project)

    assert_redirected_to project_scenes_url(@project, scene: scene.id)
    assert_not @project.reload.scenes_ready?
  end

  test "approving when every scene has an image moves the project to music" do
    confirmed_track
    scene = @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000)
    scene.images.create!(provider: "wikimedia_commons", image_url: "https://img.example/a.jpg", credit: "Jane", license: "CC0", selected: true)

    post approve_project_scenes_url(@project)

    assert_redirected_to project_render_url(@project)
    assert @project.reload.scenes_ready?

    follow_redirect!
    assert_select "li[aria-current='step']", text: /Render/
  end

  test "the AI generate tab shows the cost and balance, and is disabled without enough credits" do
    confirmed_track
    scene = @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000)

    get project_scenes_url(@project, scene: scene.id, source: "ai")

    assert_select "#swap a[aria-current=page]", text: "AI generate"
    assert_select "#swap textarea[name=prompt]", text: /Tides follow the moon/
    assert_select "#swap button[disabled]", text: "Generate · #{CreditPricing.ai_image} credits"

    @user.grant_credits!(CreditPricing.ai_image, reason: "manual_grant")
    get project_scenes_url(@project, scene: scene.id, source: "ai")
    assert_select "#swap input[type=submit][value=?]", "Generate · #{CreditPricing.ai_image} credits"
  end

  test "the AI tab starts from the prompt the app would use, not the planner's raw idea (project 51)" do
    confirmed_track
    @project.update!(settings: @project.settings.merge("ai_look" => "whiteboard", "image_mode" => "ai_all"))
    scene = @project.scenes.create!(position: 1, text: "Housing costs repeat every month.", start_ms: 0, duration_ms: 60_000,
                                    plan: { "visual_intent" => "Close-up of a monthly bill statement showing housing expenses" })

    get project_scenes_url(@project, scene: scene.id, source: "ai")

    assert_select "#swap textarea[name=prompt]", text: /\A#{Regexp.escape(Scene::DRAWN_MOMENT)} Close-up of (?:#{Scene::DRAWN_MONEY.map { Regexp.escape(_1) }.join("|")})\z/
    assert_select "#swap textarea[name=prompt]", text: /bill statement|Housing costs/, count: 0
  end

  test "the AI tab shows progress while generating and the refund note after a failure" do
    confirmed_track
    scene = @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000,
                                    ai_status: "generating")

    get project_scenes_url(@project, scene: scene.id, source: "ai")
    assert_select "#swap p[role=status]", text: /Generating an image/

    scene.update!(ai_status: "failed", ai_error: "Image generation failed: busy")
    get project_scenes_url(@project, scene: scene.id, source: "ai")
    assert_select "#swap p[role=alert]", text: /busy.*Your credits were refunded/
  end

  test "a scene card shows a loader over its thumbnail while its AI image is generating" do
    confirmed_track
    scene = @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000,
                                    ai_status: "generating")

    get project_scenes_url(@project)
    assert_select "li#scene_#{scene.id} [role=status][aria-label=?]", "Generating an AI image for scene 1"

    scene.update!(ai_status: nil)
    get project_scenes_url(@project)
    assert_select "li#scene_#{scene.id} [role=status]", count: 0
  end

  test "a selected video shows its poster with a video badge and a preview of the seconds used" do
    confirmed_track
    scene = @project.scenes.create!(position: 1, text: "Refugees crowd the trains.", start_ms: 0, duration_ms: 8_000)
    scene.images.create!(provider: "wikimedia_commons", media_type: "video", image_url: "https://upload.wikimedia.org/refugees.webm",
                         poster_url: "https://upload.wikimedia.org/refugees.jpg", credit: "Archive", license: "Public domain",
                         duration_ms: 60_000, clip_start_ms: 15_000, selected: true)

    get project_scenes_url(@project, scene: scene.id, source: "video")

    assert_select "li#scene_#{scene.id} img[src=?]", "https://upload.wikimedia.org/refugees.jpg"
    assert_select "li#scene_#{scene.id} span", text: "▶ Video"
    assert_select "span", text: "Commons video"
    assert_select "#swap video[src=?]", "https://upload.wikimedia.org/refugees.webm#t=15.0,23.0"
    assert_select "#swap a[aria-current=page]", text: "Videos"
    assert_select "#swap input[name=kind][value=video]"
  end

  test "the chosen image mode is saved when scenes are created" do
    confirmed_track

    post project_scenes_url(@project), params: { image_mode: "ai_all" }

    assert_equal "ai_all", @project.reload.image_mode
  end

  test "scene cards show whether their picture was checked, and suggested scenes offer AI" do
    confirmed_track
    checked = @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 5_000,
                                      media_check: "verified", media_note: "Shows the tide.")
    checked.images.create!(provider: "wikimedia_commons", image_url: "https://upload.wikimedia.org/a.jpg", credit: "x", license: "CC0", selected: true)
    @project.scenes.create!(position: 2, text: "The sea rises.", start_ms: 5_000, duration_ms: 5_000,
                            media_check: "ai_suggested", media_note: "No real picture fits.")
    @user.grant_credits!(20, reason: "manual_grant")

    get project_scenes_url(@project)

    assert_select "span", text: "✓ Checked"
    assert_select "span", text: "AI image suggested"
    assert_select "a[title=?]", "No real picture fits.", text: "Generate AI image"
    # No "Generate all suggested" box: each scene has its own Generate.
    assert_select "button", text: /Generate all suggested/, count: 0
  end

  test "the storyboard says each thing once: one counts line, source tags only where they differ, no status badge" do
    odd = storyboard!
    odd.images.create!(provider: "wikimedia_commons", image_url: "https://upload.wikimedia.org/a.jpg", credit: "x", license: "CC0", selected: true)
    usual = [ 2, 3 ].map do |position|
      @project.scenes.create!(position: position, text: "Scene #{position}.", start_ms: position * 2_000, duration_ms: 2_000).tap do |scene|
        scene.images.create!(provider: "wikipedia_article", image_url: "https://upload.wikimedia.org/#{position}.jpg", credit: "x",
                             license: "CC0", selected: true)
      end
    end

    get project_scenes_url(@project)

    assert_select "p", text: /3 scenes · .* · 3 free/m
    assert_select "span.rounded-full", text: /free image/, count: 0
    assert_select "#scene_#{odd.id} span", text: "Commons"
    assert_select "#scene_#{usual.first.id} span", text: "Wikipedia", count: 0
    assert_select "p", text: /Edit any scene's narration or picture/, count: 0
    assert_select "p", text: /Free sources first/, count: 0
    assert_select "[title^='Only free-licence images']", text: /Licences/
    assert_select "header", text: /Script ready/, count: 0
  end

  test "Finish names the flagged pictures and asks first; with none flagged it just finishes" do
    scene = storyboard!
    scene.images.create!(provider: "wikimedia_commons", image_url: "https://upload.wikimedia.org/a.jpg", credit: "x", license: "CC0", selected: true)
    @project.update!(voice_name: "michael")

    get project_scenes_url(@project)
    assert_select "form[action=?]:not([data-turbo-confirm])", finish_project_scenes_path(@project)

    scene.update!(media_check: "ai_flagged", media_note: "The AI picture check found: writing.")
    get project_scenes_url(@project)
    assert_select "form[action=?][data-turbo-confirm=?]", finish_project_scenes_path(@project),
                  "The picture check flagged scene 1. Finish anyway? You can redraw it first with Generate."
    assert_select "a[href=?]", "#scene_#{scene.id}", text: "⚠ 1 to review"
  end

  test "a failed opening clip is a notice on the page in plain words, and work in progress a label" do
    storyboard!
    @project.merge_settings!({ "hook" => { "status" => "failed",
                                           "error" => "Video generation failed: Insufficient available balance. 3.3327 credits are currently reserved" },
                               "thumbnail" => { "status" => "generating" } })

    get project_scenes_url(@project)

    assert_select "[data-controller=toast][data-toast-stay-value=true][data-toast-key-value]",
                  text: "Couldn't make the opening clip: Video generation failed: this engine isn't available right now. " \
                        "Please try again later. Your credits were refunded."
    assert_select "[data-controller=toast]", text: /reserved/, count: 0
    assert_select "[role=status] span", text: /Making the AI thumbnail/
  end

  test "clicking a scene card opens that scene's swap panel" do
    confirmed_track
    scene = @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000)

    get project_scenes_url(@project)

    assert_select "li#scene_#{scene.id}[data-controller=card-link][data-action=?][data-card-link-url-value=?]",
                  "click->card-link#open", project_scenes_path(@project, scene: scene.id)
  end

  test "the swap panel loads as a frame, and changes refresh the page in place" do
    confirmed_track
    @project.scenes.create!(position: 1, text: "Tides follow the moon.", start_ms: 0, duration_ms: 60_000)

    get project_scenes_url(@project)

    assert_select "turbo-frame#swap_panel[target=_top][data-turbo-action=advance] aside#swap"
    assert_select "meta[name=turbo-refresh-method][content=morph]"
    assert_select "meta[name=turbo-refresh-scroll][content=preserve]"
    assert_select "#swap a[data-turbo-frame=swap_panel]", text: "Videos"
  end

  test "the storyboard shows the AI hook while it's made and says when it failed" do
    storyboard!(step: "done")
    @project.update!(settings: @project.settings.merge("hook" => { "status" => "generating" },
                                                       "thumbnail" => { "status" => "failed" }))

    get project_scenes_url(@project)

    assert_select "[role=status] span", text: /Making the opening clip/
    assert_select "[data-controller=toast][role=alert]", text: /Couldn't make the AI thumbnail. Your credits were refunded./
  end
end
