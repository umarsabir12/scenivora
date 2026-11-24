require "test_helper"

class LandingControllerTest < ActionDispatch::IntegrationTest
  test "visitors see the landing page at the root" do
    get root_url

    assert_response :success
    assert_select "body.landing"
    assert_select "h1", text: /Get a finished/i
    assert_select "h1 .sr-only", text: "video."
    assert_select "h1[data-controller=landing-rotate][data-landing-rotate-words-value*=countdown]"
    assert_select "a[href='#{new_user_registration_path}']"
    assert_select "a[href='#{new_user_session_path}']"
  end

  test "the landing page shows every video type, every look's sample and the studios" do
    get root_url

    VideoType.all.each { |type| assert_select ".hero-types li", text: type.name }
    Ai::ImageGenerator::LOOKS.each_key { |look| assert_select ".looks img[src*=?]", "looks/#{look}" }
    CreationsController::TITLES.each_value { |title| assert_select ".studio-card h3", text: title }
    assert_select ".ex", LandingHelper::EXAMPLES.size
    assert_select "#reel .clip video[muted][loop][playsinline][poster]", LandingHelper::CLIPS.size
    LandingHelper::CLIPS.each { |clip| assert_select "#reel source[src*=?][type='video/mp4']", clip.file }
    assert_select ".ex-tab input[type=radio][checked]", 1
  end

  test "the landing page states the render's real loudness and the filler cut-off" do
    get root_url

    assert_match "−16 LUFS", response.body
    assert_match "story set before #{Media::Fillers::MODERN_BEFORE}", response.body
  end

  test "the landing page lists every narrator the app has" do
    get root_url

    assert_select ".voice b", count: Ai::SpeechGenerator::VOICES.size
  end

  test "the landing page shows no costs" do
    get root_url

    assert_no_match(/\$\d/, response.body)
    assert_no_match(/\d+ credits?\b/, response.body)
  end

  test "signed-in users get their projects at the root" do
    sign_in users(:one)

    get root_url

    assert_response :success
    assert_select "body.landing", count: 0
  end
end
