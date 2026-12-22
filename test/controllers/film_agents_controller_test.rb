require "test_helper"

class FilmAgentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @user.update!(credits_balance: 2_000)
    sign_in @user
  end

  def start(**overrides)
    post film_agents_url, params: { film_agent: { brief: "A lighthouse keeper sees a ghost ship.", seconds: "60", model_key: "runware-wan-3",
                                                  style: "cinematic", shape: "landscape", resolution: "720p", sound: "1", test_first: "1" }.merge(overrides) }
  end

  test "Video studio's third tab is Film Agent: the idea, length, engine and the estimate, then the planned films" do
    planned = Film.direct!(@user, brief: "Desert ride", seconds: 30, model_key: "runware-wan-3", options: {}, test_first: false)
    by_hand = Film.start!(@user)
    by_hand.shots.first.update!(prompt: "A rider")

    get creations_url("video")

    assert_response :success
    assert_select "[role=tab]", text: /Single clip/
    assert_select "[role=tab]", text: /Film Agent/
    assert_select "#agent form[action=?]", film_agents_path do
      assert_select "textarea[name=?]", "film_agent[brief]"
      assert_select "input[name=?][value=?][checked]", "film_agent[seconds]", "60"
      # 60 s of Wan 720p with sound (1,200) + test clips (300) + 2 start pictures (10) + voice (1).
      assert_select "[data-film-agent-target=total]", "1511"
    end
    assert_select "#agent a[href=?]", film_path(planned)
    assert_select "#films a[href=?]", film_path(by_hand)
    assert_select "#films a[href=?]", film_path(planned), count: 0
  end

  test "Start saves the film with the settings picked and opens the plan's page" do
    assert_enqueued_with(job: DirectFilmJob) { start(sound: "0") }

    film = @user.films.last
    assert_redirected_to film_path(film)
    assert_equal({ "style" => "cinematic", "shape" => "landscape", "resolution" => "720p", "sound" => false }, film.options)
    assert_equal 60, film.agent["seconds"]
    assert_equal 2_000, @user.reload.credits_balance

    follow_redirect!
    assert_select "h1", "Planning your film"
  end

  test "Start is refused without an idea, or when the balance doesn't cover the estimate" do
    assert_no_difference -> { Film.count } do
      start(brief: " ")
      assert_redirected_to creations_path("video", anchor: "agent")

      start(seconds: "300", model_key: "runware-flux-3-video")
      assert_redirected_to creations_path("video", anchor: "agent")
      assert_match(/needs about \d+ credits, and you have 2000/, flash[:alert])
    end
  end

  test "a failed plan says why" do
    film = Film.direct!(@user, brief: "An idea", seconds: 30, model_key: "runware-wan-3", options: {}, test_first: false)
    film.update!(agent: film.agent.merge("step" => "failed", "error" => "Film planner returned no shots"))

    get film_url(film)

    assert_select "h1", "The plan failed"
    assert_select "p", /Film planner returned no shots/
  end
end
