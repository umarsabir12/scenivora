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

  test "Video studio has Direct a shot, then Direct multiple clips with the user's films, then the clip history" do
    @user.films.create!(title: "Desert ride", model_key: "runware-flux-3-video", options: Film::DEFAULT_OPTIONS)
    shot = Film.start!(@user).shots.first
    ready_take(shot)
    @user.creations.create!(kind: "video", model_key: "runware-wan-3", prompt: "A lone clip", status: "failed",
                            options: { "style" => "photo", "shape" => "landscape", "duration" => 5, "resolution" => "720p" })

    get creations_url("video")

    assert_response :success
    assert_select "h1", /Direct a shot/i
    assert_select "h2#films-heading", /Direct multiple clips/i
    assert_select "form[action=?] button", films_path, text: /New film/
    assert_select "a[href=?]", film_path(@user.films.find_by(title: "Desert ride")), text: /Desert ride/
    assert_select "#history-heading", "Your results"
    assert_select "li", text: /A lone clip/
    assert_select "li", text: /A shot/, count: 0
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

    patch film_url(film), params: { film: { title: "Desert ride", model_key: "runware-wan-3", options: { style: "photo", resolution: "1080p" } } }
    assert_equal [ "Desert ride", "runware-wan-3", "photo", "1080p" ], [ film.reload.title, film.model_key, film.style, film.resolution ]

    patch film_shot_url(film, shot), params: { film_shot: { prompt: "A rider crests a dune", duration: 10 } }
    assert_equal [ "A rider crests a dune", 10 ], [ shot.reload.prompt, shot.duration ]

    assert_enqueued_with(job: GenerateCreationJob) do
      post take_film_shot_url(film, shot)
    end
    take = shot.takes.last
    assert_equal 400, take.credits_charged, "10 s at 1080p on Wan 3.0 is 40 credits a second"
    assert_equal 100, @user.reload.credits_balance
    assert_equal({ "style" => "photo", "shape" => "landscape", "resolution" => "1080p", "sound" => true, "duration" => 10 }, take.options)

    post film_shots_url(film)
    second = film.shots.reload.last
    assert second.continues?, "a new shot carries on from the one before"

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

  test "another user's film is not found" do
    film = Film.start!(users(:two))

    get film_url(film)
    assert_response :not_found
  end
end
