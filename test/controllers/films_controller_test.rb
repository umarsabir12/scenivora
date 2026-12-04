require "test_helper"

class FilmsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @user.update!(credits_balance: 500)
    sign_in @user
  end

  def new_film
    post films_url
    @user.films.last
  end

  def ready_take(shot)
    @user.creations.create!(kind: "video", film_shot: shot, model_key: shot.film.model_key, prompt: "A shot", status: "ready",
                            options: shot.film.take_options(shot.duration)).tap do |take|
      take.file.attach(io: StringIO.new("MP4"), filename: "take.mp4", content_type: "video/mp4")
    end
  end

  test "Video studio has Single clip and Film tabs: the clip form in the order people think, and the user's films" do
    @user.films.create!(title: "Desert ride", model_key: "runware-flux-3-video", options: Film::DEFAULT_OPTIONS)
    shot = Film.start!(@user).shots.first
    ready_take(shot)
    untouched = Film.start!(@user)
    @user.creations.create!(kind: "video", model_key: "runware-wan-3", prompt: "A lone clip", status: "failed",
                            options: { "style" => "photo", "shape" => "landscape", "duration" => 5, "resolution" => "720p" })

    get creations_url("video")

    assert_response :success
    assert_select "h1", /Make an AI video/i
    assert_select "[role=tablist] button[role=tab][aria-controls=clip][aria-selected=true]", text: /Single clip/
    assert_select "[role=tablist] button[role=tab][aria-controls=films]", text: /Film/
    steps = css_select("#clip p.studio-mono").map(&:text).grep(/\A0\d —/).map { |text| text.squish }
    assert_equal [ "01 — Describe the shot", "02 — Look", "03 — Format", "04 — Engine the AI model that makes it" ], steps
    assert_select "input[type=radio][name='creation[model_key]'][value=runware-wan-3][checked]"
    assert_select "[data-video-studio-target=engineName]", text: /Wan 3\.0/
    assert_select "#clip details summary [data-video-studio-target=lookName]"
    assert_select "#clip #history-heading", "Your clips"
    assert_select "#clip li", text: /A lone clip/
    assert_select "li", text: /A shot/, count: 0

    assert_select "#films[hidden] h2#films-heading", /Your films/i
    assert_select "#films form[action=?] button", films_path, text: /New film/
    assert_select "#films a[href=?]", film_path(@user.films.find_by(title: "Desert ride")), text: /Desert ride/
    assert_select "#films a[href=?]", film_path(untouched), 0, "an untouched empty film isn't listed"
  end

  test "a new film opens with one shot to describe" do
    assert_difference -> { @user.films.count } => 1, -> { FilmShot.count } => 1 do
      post films_url
    end

    film = @user.films.last
    assert_redirected_to film_url(film)
    follow_redirect!
    assert_select "input[name='film[title]'][value='Untitled film']"
    assert_select "textarea[name='film_shot[prompt]']", count: 1
    assert_select "form[action=?] button[disabled]", take_film_shot_path(film, film.shots.first)
    assert_select "form[action=?] button[disabled]", join_film_path(film)
  end

  test "settings, shots and takes: describe, add, make a take, then join" do
    film = new_film
    shot = film.shots.first

    patch film_url(film), params: { film: { title: "Desert ride", model_key: "runware-flux-3-video", options: { shape: "square", style: "neon" } } }
    assert_equal [ "Desert ride", "runware-wan-3", "square" ], [ film.reload.title, film.model_key, film.shape ], "only the title and shape are the film's"
    patch film_url(film), params: { film: { options: { shape: "landscape" } } }

    patch film_shot_url(film, shot), params: { film_shot: { prompt: "A rider crests a dune", duration: 10, model_key: "runware-wan-3",
                                                            options: { style: "photo", resolution: "1080p", sound: "1" } } }
    assert_equal [ "A rider crests a dune", 10, "photo", "1080p" ], [ shot.reload.prompt, shot.duration, shot.style, shot.resolution ]

    assert_enqueued_with(job: GenerateCreationJob) do
      post take_film_shot_url(film, shot)
    end
    take = shot.takes.last
    assert_equal 400, take.credits_charged, "10 s at 1080p on Wan 3.0 is 40 credits a second"
    assert_equal 100, @user.reload.credits_balance
    assert_equal({ "style" => "photo", "shape" => "landscape", "resolution" => "1080p", "sound" => true, "duration" => 10, "draft" => false }, take.options)

    post film_shots_url(film)
    second = film.shots.reload.last
    assert_equal "previous", second.start_source, "a new shot carries on from the one before"
    assert_equal [ "runware-wan-3", "photo", "1080p", 10 ], [ second.model_key, second.style, second.resolution, second.duration ]

    patch film_shot_url(film, second), params: { film_shot: { prompt: "He rides down" } }
    post take_film_shot_url(film, second)
    assert_match "make a take of shot 1 first", flash[:alert]

    take.update!(status: "ready")
    take.file.attach(io: StringIO.new("MP4"), filename: "take.mp4", content_type: "video/mp4")
    post join_film_url(film)
    assert_equal "Every shot needs a finished take first.", flash[:alert]

    ready_take(second)
    assert_enqueued_with(job: JoinFilmJob) { post join_film_url(film) }
    assert film.reload.joining?
  end

  test "a take needs a description and enough credits, and charges nothing otherwise" do
    film = new_film
    shot = film.shots.first

    assert_no_enqueued_jobs(only: GenerateCreationJob) { post take_film_shot_url(film, shot) }
    assert_equal "Describe shot 1 first.", flash[:alert]

    shot.update!(prompt: "Waves")
    @user.update!(credits_balance: 3)
    assert_no_enqueued_jobs(only: GenerateCreationJob) { post take_film_shot_url(film, shot) }
    assert_match "You have 3", flash[:alert]
    assert_equal 3, @user.reload.credits_balance
  end

  test "picking a take, moving and removing shots, and the last shot can't go" do
    film = new_film
    first = film.shots.first
    older = ready_take(first)
    ready_take(first)
    pending = @user.creations.create!(kind: "video", film_shot: first, model_key: film.model_key, prompt: "x",
                                      options: film.take_options(5))

    patch film_shot_url(film, first), params: { film_shot: { take_id: pending.id } }
    assert_equal "That take isn't ready.", flash[:alert]
    patch film_shot_url(film, first), params: { film_shot: { take_id: older.id } }
    assert_equal older, first.reload.chosen_take

    delete film_shot_url(film, first)
    assert_equal "A film needs at least one shot.", flash[:alert]

    post film_shots_url(film)
    second = film.shots.reload.last
    post move_film_shot_url(film, second, step: -1)
    assert_equal [ second, first ], film.shots.reload.to_a

    assert_no_difference -> { Creation.count } do
      delete film_shot_url(film, first)
    end
    assert_equal [ second ], film.shots.reload.to_a
    assert_nil older.reload.film_shot_id, "a removed shot's takes stay in My media"
  end

  test "a shot's Character chip picks who is in it, a new shot keeps them, and Generate draws with them" do
    film = new_film
    shot = film.shots.first
    character = @user.characters.create!(name: "Old Captain", picture: { io: StringIO.new("\xFF\xD8jpeg".b), filename: "c.jpg", content_type: "image/jpeg" })

    get film_url(film)
    assert_select "details summary", text: /Character/
    assert_select "input[type=radio][name=?][value=?]", "film_shot[character_id]", character.id.to_s
    assert_select "a[href=?]", new_character_path, text: "+ New character"

    patch film_shot_url(film, shot), params: { film_shot: { character_id: character.id } }
    assert_equal character, shot.reload.character
    get film_url(film)
    assert_select "details summary", text: /Old Captain/
    assert_select "button", text: /Generate with Old Captain · 5 cr/

    post film_shots_url(film)
    assert_equal character, film.shots.reload.last.character

    patch film_shot_url(film, shot), params: { film_shot: { character_id: "" } }
    assert_nil shot.reload.character

    theirs = users(:two).characters.create!(name: "Theirs", picture: { io: StringIO.new("\xFF\xD8jpeg".b), filename: "c.jpg", content_type: "image/jpeg" })
    patch film_shot_url(film, shot), params: { film_shot: { character_id: theirs.id } }
    assert_nil shot.reload.character
    assert_match(/isn't yours/, flash[:alert])
  end

  test "another user's film is not found" do
    film = Film.start!(users(:two))

    get film_url(film)
    assert_response :not_found
  end

  test "a shot card has its settings, start frame, AI Enhance, takes, test clip and final" do
    film = new_film
    shot = film.shots.first
    shot.update!(prompt: "A rider at dawn")
    ready_take(shot)
    post film_shots_url(film)

    get film_url(film)

    assert_select "##{ActionView::RecordIdentifier.dom_id(shot)}" do
      assert_select "select[name='film_shot[model_key]'] option[selected][value=?]", "runware-wan-3"
      assert_select "select[name='film_shot[options][style]'] option[selected][value=cinematic]"
      assert_select "select[name='film_shot[options][resolution]'] option[selected]", "720p"
      assert_select "select[name='film_shot[duration]'] option[selected]", "5 s"
      assert_select "input[type=checkbox][name='film_shot[options][sound]'][checked]"
      assert_select "form[action=?] button", keyframe_film_shot_path(film, shot), text: /Generate · 5 cr/
      assert_select "input[type=file][name='film_shot[start_image]']"
      assert_select "button[data-action='media-picker#open'][data-media-picker-url-param=?]", film_shot_path(film, shot), text: "My media"
      assert_select "button", text: /End of shot/, count: 0
      assert_select "form[data-controller=prompt-enhance] button[data-action='prompt-enhance#enhance']", text: /AI Enhance/
      assert_select "button[data-phrase]", 0
      assert_select "button[data-film-shot-target=takeButton]", text: /T1 ★/
      assert_select "form[action=?] button", take_film_shot_path(film, shot, draft: "1"), text: /Test clip · 25 cr/
      assert_select "form[action=?] button", take_film_shot_path(film, shot), text: /Final take · 100 cr/
    end
    assert_select "##{ActionView::RecordIdentifier.dom_id(film.shots.last)}", 0, "only the open shot's editor is on the page"
    assert_select "select[name='film[model_key]']", 0
    assert_select "input[type=radio][name='film[options][shape]']", Creation::VIDEO_SHAPES.size

    get film_url(film, shot: film.shots.last.id)
    assert_select "##{ActionView::RecordIdentifier.dom_id(film.shots.last)} button", text: "End of shot 1"
  end

  test "the filmstrip shows every shot with its state and name, and opens one in the editor" do
    film = new_film
    first = film.shots.first
    first.update!(prompt: "Spartans lock their shields across the narrow pass at dawn")
    ready_take(first)
    second = film.shots.create!(title: "Arrows darken the sky")

    get film_url(film, shot: second.id)

    assert_select "section[aria-label=Shots] li[data-id]", 2
    assert_select "a[href=?][aria-current=true]", film_path(film, shot: second.id), text: /Arrows darken the sky/
    assert_select "a[href=?]", film_path(film, shot: first.id), text: /Spartans lock their shields across/
    assert_select "a[href=?] span", film_path(film, shot: first.id), text: "Final"
    assert_select "#{"#" + ActionView::RecordIdentifier.dom_id(second)} input[name='film_shot[title]'][value=?]", "Arrows darken the sky"
    assert_select "form[action=?] button", film_shots_path(film), text: /\+ Shot/
    assert_select "summary", text: /My films \(1\)/
    assert_select "button[data-action='film-preview#open']", text: /Preview film/
  end

  test "the shots can be put in a new order, and a shot's name saves itself" do
    film = new_film
    first = film.shots.first
    second = film.shots.create!
    third = film.shots.create!

    post reorder_film_shots_url(film, format: :json), params: { ids: [ third.id, first.id, second.id ] }, as: :json
    assert_response :no_content
    assert_equal [ third, first, second ], film.reload.shots.to_a

    patch film_shot_url(film, first, format: :json), params: { film_shot: { title: "The shield wall" } }, as: :json
    assert_equal "The shield wall", first.reload.title
  end

  test "Finals for all makes a final take of every shot that can have one, and the rest wait" do
    film = new_film
    first = film.shots.first
    first.update!(prompt: "Shields lock")
    take = ready_take(first)
    take.update!(options: take.options.merge("draft" => true))
    second = film.shots.create!(prompt: "Arrows fall", start_source: "previous")
    @user.update!(credits_balance: 1_000)

    get film_url(film)
    assert_select "form[action=?][data-turbo-confirm*='shot 1 for 100 credits'] button", finals_film_path(film), text: /Finals for all · 100 cr/

    assert_difference -> { first.takes.count } => 1, -> { second.takes.count } => 0 do
      post finals_film_url(film)
    end
    assert_equal 900, @user.reload.credits_balance
    assert_match "Shot 2 carries on from a shot without a final take yet", flash[:notice]
    assert_not first.takes.last.draft?
  end

  test "a shot starts from a picture picked from My media, only the user's own" do
    film = new_film
    shot = film.shots.first
    picture = @user.creations.create!(kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "A rider", status: "ready",
                                      options: { "style" => "photo", "size" => "1536x1024" })
    picture.file.attach(io: File.open(file_fixture("scene.png")), filename: "rider.png", content_type: "image/png")

    get film_url(film)
    assert_select "dialog button[name='film_shot[start_creation_id]'][value=?]", picture.id.to_s

    patch film_shot_url(film, shot), params: { film_shot: { start_creation_id: picture.id } }
    assert shot.reload.starts_from_image?
    assert_equal picture.file.blob, shot.start_image.blob

    other = users(:two).creations.create!(kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "Not mine", status: "ready",
                                          options: { "style" => "photo", "size" => "1536x1024" })
    other.file.attach(io: File.open(file_fixture("scene.png")), filename: "other.png", content_type: "image/png")
    patch film_shot_url(film, shot), params: { film_shot: { start_creation_id: other.id } }
    assert_response :not_found
    assert_equal picture.file.blob, shot.reload.start_image.blob
  end

  test "a test clip is charged at the draft engine's price" do
    film = new_film
    shot = film.shots.first
    shot.update!(prompt: "Waves")

    post take_film_shot_url(film, shot, draft: "1")

    take = shot.takes.last
    assert_equal [ "runware-minimax-h3-lite", 25 ], [ take.model_key, take.credits_charged ]
    assert take.draft?
    assert_match "Making a test clip of shot 1", flash[:notice]
  end

  test "Generate charges for a start picture and Upload sets one" do
    film = new_film
    shot = film.shots.first

    post keyframe_film_shot_url(film, shot)
    assert_equal "Describe shot 1 first.", flash[:alert]

    shot.update!(prompt: "A rider at dawn")
    assert_enqueued_with(job: GenerateShotKeyframeJob) { post keyframe_film_shot_url(film, shot) }
    assert_equal 495, @user.reload.credits_balance
    assert shot.reload.making_keyframe?

    patch film_shot_url(film, shot), params: { film_shot: { start_image: fixture_file_upload("scene.png", "image/png") } }
    assert shot.reload.starts_from_image?
    patch film_shot_url(film, shot), params: { film_shot: { start_source: "" } }
    assert_nil shot.reload.start_source
  end

  test "a shot card has the narration above the scene, and the narration saves itself" do
    film = new_film
    shot = film.shots.first

    patch film_shot_url(film, shot, format: :json), params: { film_shot: { narration: "For three days, three hundred men held the pass." } }, as: :json
    assert_response :no_content
    assert_equal "For three days, three hundred men held the pass.", shot.reload.narration

    get film_url(film)
    assert_select "##{ActionView::RecordIdentifier.dom_id(shot)}" do
      assert_select "textarea[name='film_shot[narration]'][data-autosave-attribute=narration]", text: /three hundred men/
      assert_select "textarea[name='film_shot[prompt]'][data-autosave-attribute=prompt]"
      assert_select "[data-film-shot-target=spoken]", text: /~4 s spoken/
      assert_select "label", text: "What we see"
    end
  end

  test "the description saves itself as JSON, and a bad one says why" do
    film = new_film
    shot = film.shots.first

    patch film_shot_url(film, shot, format: :json), params: { film_shot: { prompt: "A rider at dawn, the camera slowly pushes in" } }, as: :json
    assert_response :no_content
    assert_equal "A rider at dawn, the camera slowly pushes in", shot.reload.prompt

    patch film_shot_url(film, shot, format: :json), params: { film_shot: { prompt: "x" * (Creation::MAX_VIDEO_PROMPT + 1) } }, as: :json
    assert_response :unprocessable_entity
    assert_predicate response.parsed_body["errors"], :any?
  end

  test "Direct multiple clips reopens an untouched film instead of making another" do
    film = new_film
    assert_no_difference -> { Film.count } do
      post films_url
    end
    assert_redirected_to film_url(film)
  end

  test "joining asks first when a shot only has a test clip, and the top shows a whole-film estimate" do
    film = new_film
    shot = film.shots.first
    shot.update!(prompt: "A rider at dawn")
    take = ready_take(shot)
    take.update!(options: take.options.merge("draft" => true))

    get film_url(film)
    assert_select "[role=status]", text: /Shot 1 only has a test clip/
    assert_select "form[action=?][data-turbo-confirm]", join_film_path(film)
    assert_select "p", text: /A final take of every shot: about #{film.credits_for_all_final} credits/
    assert_select "form[action=?][data-controller~=auto-submit]", film_path(film)
  end
end
