require "test_helper"

class ProjectsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @project = @user.projects.create!(prompt: "Why octopuses have three hearts", tone: "casual", target_length_minutes: 3)
  end

  test "redirects anonymous visitors to sign in" do
    get projects_url

    assert_redirected_to new_user_session_url
  end

  test "index lists only the signed-in user's projects" do
    other = users(:two).projects.create!(prompt: "Secret project from another creator", tone: "casual", target_length_minutes: 3)
    sign_in @user

    get projects_url

    assert_response :success
    assert_select "h2", text: @project.title
    assert_select "h2", text: other.title, count: 0
  end

  test "a project card shows its first scene's picture, as a small Wikimedia thumbnail" do
    first = @project.scenes.create!(position: 1, text: "The tank burst.", start_ms: 0, duration_ms: 5_000)
    second = @project.scenes.create!(position: 2, text: "Molasses filled the street.", start_ms: 5_000, duration_ms: 5_000)
    second.images.create!(provider: "wikimedia_commons", image_url: "https://upload.wikimedia.org/second.jpg",
                          credit: "x", license: "Public domain", selected: true)
    first.images.create!(provider: "wikimedia_commons", image_url: "https://upload.wikimedia.org/wikipedia/commons/a/ab/First.jpg",
                         credit: "x", license: "Public domain", selected: true)
    sign_in @user

    get projects_url

    assert_select "img[src=?]", "https://thumb.wikimedia.org/wikipedia/commons/thumb/a/ab/First.jpg/500px-First.jpg"
  end

  test "a project card links to its next step and the filters show counts" do
    rendered = @user.projects.create!(prompt: "The Panama Canal opens", tone: "documentary", target_length_minutes: 5,
                                      status: "rendered", settings: { "storyboard" => true })
    sign_in @user

    get projects_url

    assert_select "a[href=?]", project_scenes_path(@project), text: /Review the storyboard/
    assert_select "a[href=?]", project_publish_path(rendered), text: /Write the YouTube details/
    assert_select "nav[aria-label='Filter projects'] a", text: /All\s+2/
    assert_select "nav[aria-label='Filter projects'] a", text: /Rendered\s+1/
    assert_select "form[action=?][method=post]", projects_path, count: 0
    assert_select "a[href=?]", new_project_path, text: /New project/
    assert_select "a[href=?]", new_short_project_path, 0
  end

  test "search finds projects by title or brief, in any case, and keeps the filter" do
    @user.projects.create!(prompt: "How the Panama Canal was dug", tone: "documentary", target_length_minutes: 5)
    @user.projects.create!(prompt: "Tides", title: "Why the sea goes out", tone: "documentary", target_length_minutes: 5)
    sign_in @user

    get projects_url(q: "panama")
    assert_select "ul[role=list] li h2", text: "How the Panama Canal was dug"
    assert_select "ul[role=list] li", 1
    assert_select "[role=status]", text: /1 project matching “panama”/

    get projects_url(q: "TIDES")
    assert_select "ul[role=list] li h2", text: "Why the sea goes out"

    get projects_url(q: "100%_off")
    assert_select "ul[role=list]", 0
    assert_select "p", text: "No title or brief has those words."

    get projects_url(q: "panama", filter: "rendered")
    assert_select "input[type=hidden][name=filter][value=rendered]"
    assert_select "nav[aria-label='Filter projects'] a[href=?]", projects_path(q: "panama"), text: /All/
  end

  test "a long list shows a page of cards, and Show more adds the next ones, opening on the first new card" do
    older = 25.times.map do |index|
      @user.projects.create!(prompt: "Story #{index}", tone: "documentary", target_length_minutes: 5, created_at: (index + 1).days.ago)
    end
    sign_in @user

    get projects_url
    assert_select "ul[role=list] li", ProjectsController::PER_PAGE
    # The newest is @project, then the stories; the next page opens on the 24th story.
    assert_select "a[href=?]", projects_path(page: 2, anchor: "project_#{older[23].id}"), text: "Show more (2 left)"

    get projects_url(page: 2)
    assert_select "ul[role=list] li", 26
    assert_select "a", text: /Show more/, count: 0
  end

  test "new renders the project form with its defaults" do
    sign_in @user

    get new_project_url

    assert_response :success
    assert_select "form[action=?] textarea[name='project[prompt]']", projects_path
    assert_select "textarea[name='project[instructions]']"
    assert_select "input[name='project[tone]']", 0
    assert_select "[name='project[ai_hook]'], [name='project[ai_hook_look]']", 0
    assert_select "input[type=radio][name='project[target_length_minutes]'][value='6'][checked]"
    assert_select "input[type=radio][name='project[ai_look]'][value=photo][checked]"
    assert_select "input[type=radio][name='project[video_type]'][value=documentary][checked]"
    assert_select "input[type=radio][name='project[video_type]']", VideoType.all.size
    assert_select "input[type=radio][name='project[video_type]'][value=sleep][data-look=watercolor]"
    assert_select "#sidebar a[aria-current=page]", text: "New project"
  end

  test "the form puts the idea first, its placeholder an example for the type, and the setup in rows" do
    sign_in @user

    get new_project_url

    assert_select "textarea[name='project[prompt]'][autofocus]"
    assert_select "textarea[name='project[prompt]'][placeholder=?]", "e.g. #{VideoType.find("documentary").example}"
    assert_select "button[data-action='video-type#example']", 0
    assert_select "details[name=setup]", 3
    assert_select "[data-video-type-target=typeName]", text: "Documentary"
    assert_select "[data-video-type-target=lengthName]", text: "6 minutes"
    assert_select "[data-video-type-target=lookName]", text: "Documentary photo"
    assert_select "label", text: /LTX-2\.3|Best value/, count: 0
  end

  test "New project has Video and Short tabs; a Short is vertical, up to 3 minutes, with no Length row" do
    sign_in @user

    get new_project_url
    assert_select "input[type=hidden][name='project[video_format]'][value=long]"
    assert_select "[role=tablist] button[role=tab][data-format=long][aria-selected=true]", text: /Video/
    assert_select "[role=tablist] button[role=tab][data-format=short][aria-selected=false]", text: /Short/
    assert_select "details[data-format-only=long]:not([hidden]) input[name='project[target_length_minutes]']", Project::TARGET_LENGTH_MINUTES.count
    assert_select "#sidebar a", text: "New Short", count: 0

    # The Short tab, opened directly (the old New Short address still works).
    get new_short_project_url
    assert_response :success
    assert_select "h1 [data-format-only=short]:not([hidden])", text: "Short"
    assert_select "h1 [data-format-only=long][hidden]", text: "video"
    assert_select "input[type=hidden][name='project[video_format]'][value=short]"
    assert_select "button[role=tab][data-format=short][aria-selected=true]"
    assert_select "details[data-format-only=long][hidden]"
    assert_select "#sidebar a[aria-current=page]", text: "New project"
    assert_select "[data-video-type-target=runScenes]", text: "Vertical 9:16, up to 3 minutes, a new picture every few seconds"
    assert_select "p[data-format-only=short]", text: /up to 3 minutes/

    post projects_url, params: { project: { prompt: "The night the Panama Canal opened", video_format: "short", video_type: "mystery" } }
    project = Project.order(:created_at).last
    assert project.short?
    assert_equal 1, project.target_length_minutes
    assert_equal({ width: 1080, height: 1920 }, project.frame_size)
    assert_equal "portrait", project.ai_shape

    get projects_url
    assert_select "li", text: /Mystery · Short/
  end

  test "create refuses a topic of random letters and starts nothing" do
    sign_in @user

    assert_no_difference -> { Project.count } do
      assert_no_enqueued_jobs only: ProduceVideoJob do
        post projects_url, params: { project: { prompt: "asdkjhqwe", target_length_minutes: 4, video_type: "explainer" } }
      end
    end
    assert_response :unprocessable_entity
    assert_includes response.body, "Topic needs real words"
  end

  test "create keeps the narrator picked, and an unknown one means the type's" do
    sign_in @user

    post projects_url, params: { project: { prompt: "Why we procrastinate", target_length_minutes: 4, video_type: "explainer", voice_name: "emma" } }
    project = Project.order(:created_at).last
    assert_equal "emma", project.voice_name
    assert_equal "emma", project.narrator

    post projects_url, params: { project: { prompt: "Why we procrastinate", target_length_minutes: 4, video_type: "explainer", voice_name: "robot" } }
    project = Project.order(:created_at).last
    assert_nil project.voice_name
    assert_equal "heart", project.narrator
  end

  test "the form groups the drawn looks, offers your own style and both picture modes" do
    sign_in @user

    get new_project_url

    Ai::ImageGenerator::DRAWN_LOOKS.each do |look|
      assert_select "input[type=radio][name='project[ai_look]'][value=?][data-drawn=true]", look
    end
    assert_select "input[type=radio][name='project[ai_look]'][value=photo][data-drawn=false]"
    assert_select "input[type=radio][name='project[ai_look]'][value=custom]"
    assert_select "[data-video-type-target=custom][hidden] input[name='project[custom_look]']"
    assert_select "input[type=radio][name='project[image_mode]'][value=real_first][checked]"
    assert_select "input[type=radio][name='project[image_mode]'][value=ai_all]"
  end

  test "an AI image for every scene that the balance can't pay for doesn't start, and says why" do
    sign_in @user
    @user.grant_credits!(20, reason: "manual_grant")

    assert_no_difference -> { Project.count } do
      post projects_url, params: { project: { prompt: "Why we procrastinate", target_length_minutes: 3, ai_look: "stickman", image_mode: "ai_all" } }
    end
    assert_response :unprocessable_entity
    assert_select "p", text: /needs about 90 credits at this length, and you have 20/
    assert_select "button[type=submit][disabled][data-brief-estimate-target=submit]"

    assert_difference -> { Project.count } do
      post projects_url, params: { project: { prompt: "Why we procrastinate", target_length_minutes: 3, ai_look: "stickman", image_mode: "real_first" } }
    end
  end

  test "create keeps AI pictures for every scene and the user's own style" do
    sign_in @user
    @user.grant_credits!(200, reason: "manual_grant")

    post projects_url, params: { project: { prompt: "Why we procrastinate", target_length_minutes: 4, video_type: "explainer",
                                            ai_look: "custom", custom_look: "  Paper cut-out collage  ", image_mode: "ai_all" } }

    project = Project.order(:created_at).last
    assert_equal "ai_all", project.image_mode
    assert_equal "custom", project.ai_look
    assert_equal "Paper cut-out collage", project.custom_look
    assert_equal "Your own style", project.look_options["custom"]

    post projects_url, params: { project: { prompt: "Why we procrastinate", target_length_minutes: 4, ai_look: "custom", image_mode: "all" } }
    project = Project.order(:created_at).last
    assert_equal "photo", project.ai_look, "own style with no description falls back"
    assert_equal "real_first", project.image_mode
  end

  test "create keeps the type of video and takes its tone, and an unknown type becomes a documentary" do
    sign_in @user

    post projects_url, params: { project: { video_type: "countdown", prompt: "The greatest cavalry charges", tone: "dramatic", target_length_minutes: 6 } }
    project = Project.order(:created_at).last
    assert_equal "countdown", project.video_type.key
    assert_equal "dramatic", project.tone

    post projects_url, params: { project: { video_type: "sleep", prompt: "A quiet day in old Cairo", tone: "dramatic", target_length_minutes: 6 } }
    assert_equal "calm", Project.order(:created_at).last.tone, "the tone comes from the type, not the form"

    post projects_url, params: { project: { video_type: "vlog", prompt: "The greatest cavalry charges", tone: "dramatic", target_length_minutes: 6 } }
    assert_equal "documentary", Project.order(:created_at).last.video_type.key

    get projects_url
    assert_select "li", text: /Countdown · ~6 min/
  end

  test "the sidebar groups New project and Recent projects, and a project's pages count as recent" do
    sign_in @user

    get projects_url
    assert_select "#sidebar a[aria-current=page]", text: "Recent projects"

    get project_scenes_url(@project)
    assert_select "#sidebar a[aria-current=page]", text: "Recent projects"
  end

  test "create keeps the AI image look, and an unknown one becomes a documentary photo" do
    sign_in @user

    post projects_url, params: { project: { prompt: "The Ottoman siege of Vienna", tone: "documentary", target_length_minutes: 6, ai_look: "vintage" } }
    assert_equal "vintage", Project.order(:created_at).last.ai_look

    post projects_url, params: { project: { prompt: "The Ottoman siege of Vienna", tone: "documentary", target_length_minutes: 6, ai_look: "crayon" } }
    assert_equal "photo", Project.order(:created_at).last.ai_look
  end

  test "create keeps the story and look notes apart; the opening clip isn't a choice" do
    sign_in @user

    post projects_url, params: { project: { prompt: "The Battle of Mohacs", tone: "dramatic", target_length_minutes: 5,
                                            ai_hook: "runware-ltx-2-3-fast", ai_hook_look: "watercolor", ai_thumbnail: "1",
                                            instructions: "Focus on the river crossing.", look_notes: "  Misty dawn, muted greens. " } }
    project = Project.order(:created_at).last
    assert_equal [ Project::HOOK_ENGINE_KEY, "cinematic" ], [ project.ai_hook.key, project.ai_hook_look ]
    assert_equal [ "Focus on the river crossing.", "Misty dawn, muted greens." ], [ project.instructions, project.look_notes ]
    assert_not project.ai_thumbnail?, "the thumbnail is asked for on Publish now"

    post projects_url, params: { project: { prompt: "The Battle of Mohacs", tone: "dramatic", target_length_minutes: 5 } }
    project = Project.order(:created_at).last
    assert_equal [ Project::HOOK_ENGINE_KEY, nil ], [ project.ai_hook.key, project.look_notes ]
  end

  test "the form shows the most the run can cost: AI images and the opening clip, no thumbnail" do
    sign_in @user

    get new_project_url

    # 6 minutes is about 36 scenes; at most each needs an AI image.
    assert_select "[data-brief-estimate-target=imagesLabel]", text: "AI images, only for gaps (≤ 36)"
    assert_select "[data-brief-estimate-target=images]", text: (36 * CreditPricing.ai_image).to_s
    hook = Project.hook_format(CreationModels.find_video(Project::HOOK_ENGINE_KEY)).last
    assert_select "dt", text: "Opening clip, #{Project::HOOK_MAX_SECONDS} s"
    assert_select "[data-brief-estimate-hook-value='#{hook}']"
    assert_select "[data-brief-estimate-target=thumbnail]", count: 0
    assert_select "input[name='project[ai_thumbnail]']", count: 0
    assert_select "[data-brief-estimate-target=total]", text: (36 * CreditPricing.ai_image + hook).to_s
    assert_select "input[name='project[ai_image_limit]']", count: 0
    assert_select "input[name='project[ai_hook]']", count: 0
  end

  test "the form doesn't ask for a voice: it's picked on the storyboard" do
    sign_in @user

    get new_project_url

    assert_select "select[name='project[voice_name]']", 0
    assert_select "[data-controller=voice-preview]", 0
    assert_select "[data-video-type-target=runFinish]", text: /pick the narrator/
    assert_select "textarea[name='project[look_notes]']"
    assert_select "label", text: "Story notes"
  end

  test "create saves the project for the current user and opens it" do
    sign_in @user

    assert_difference -> { @user.projects.count }, 1 do
      post projects_url, params: {
        project: { prompt: "How lighthouses guided sailors", tone: "inspirational", target_length_minutes: 6 }
      }
    end

    project = Project.order(:created_at).last
    assert_redirected_to project_scenes_url(project)
    assert project.draft?
  end

  test "create starts making the video and opens its storyboard" do
    sign_in @user

    assert_enqueued_with(job: ProduceVideoJob) do
      post projects_url, params: { project: { prompt: "How lighthouses guided sailors", tone: "documentary", target_length_minutes: 4 } }
    end

    project = Project.order(:created_at).last
    assert project.producing?
    assert_redirected_to project_scenes_url(project)
  end

  test "create keeps the instructions" do
    sign_in @user

    post projects_url, params: {
      project: { prompt: "Prince Philip's escape from Greece", tone: "dramatic", target_length_minutes: 5,
                 instructions: "Focus on the escape." }
    }

    project = Project.order(:created_at).last
    assert_equal "Focus on the escape.", project.instructions
  end

  test "create with an invalid brief re-renders the form" do
    sign_in @user

    assert_no_difference -> { Project.count } do
      post projects_url, params: { project: { prompt: "", tone: "casual", target_length_minutes: 3 } }
    end

    assert_response :unprocessable_entity
  end

  test "a project opens on its storyboard" do
    sign_in @user

    get project_url(@project)

    assert_redirected_to project_scenes_url(@project)
  end

  test "show returns not found for another user's project" do
    other = users(:two).projects.create!(prompt: "Another creator's brief", tone: "casual", target_length_minutes: 3)
    sign_in @user

    get project_url(other)

    assert_response :not_found
  end
end
