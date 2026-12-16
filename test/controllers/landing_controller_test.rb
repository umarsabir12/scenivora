require "test_helper"

class LandingControllerTest < ActionDispatch::IntegrationTest
  test "visitors see the YouTube page at /youtube" do
    get youtube_landing_url

    assert_response :success
    assert_select "body.landing"
    assert_select "h1", text: /Get a finished/i
    assert_select "h1 .sr-only", text: "video."
    assert_select "h1[data-controller=landing-rotate][data-landing-rotate-words-value*=countdown]"
    assert_select "a[href='#{new_user_registration_path}']"
    assert_select "a[href='#{new_user_session_path}']"
  end

  test "the landing page shows every video type, every look's sample and the studios" do
    get youtube_landing_url

    VideoType.all.each { |type| assert_select ".hero-types li", text: type.name }
    Ai::ImageGenerator::LOOKS.each_key { |look| assert_select ".looks img[src*=?]", "looks/#{look}" }
    CreationsController::TITLES.each_value { |title| assert_select ".studio-card h3", text: title }
    assert_select ".ex", LandingHelper::EXAMPLES.size
    assert_select "#reel .clip video[muted][loop][playsinline][poster]", LandingHelper::CLIPS.size
    LandingHelper::CLIPS.each { |clip| assert_select "#reel source[src*=?][type='video/mp4']", clip.file }
    assert_select ".ex-tab input[type=radio][checked]", 1
  end

  test "the landing page states the render's real loudness and the filler cut-off" do
    get youtube_landing_url

    assert_match "−16 LUFS", response.body
    assert_match "story set before #{Media::Fillers::MODERN_BEFORE}", response.body
  end

  test "the landing page lists every narrator the app has" do
    get youtube_landing_url

    assert_select ".voice b", count: Ai::SpeechGenerator::VOICES.size
  end

  test "the landing page shows no costs" do
    get youtube_landing_url

    assert_no_match(/\$\d/, response.body)
    assert_no_match(/\d+ credits?\b/, response.body)
  end

  test "signed-in users get their projects at the root and their channels at /youtube" do
    sign_in users(:one)

    get root_url
    assert_response :success
    assert_select "body.landing", count: 0

    get "/youtube"
    assert_response :success
    assert_select "body.landing", count: 0
  end

  test "visitors see the home page at the root, with every kind of thing Scenivora makes" do
    get root_url

    assert_response :success
    assert_select "body.landing"
    assert_select "h1", text: /One sentence\Win/i
    %w[video image voice youtube formats how rules].each { |id| assert_select "section##{id}" }
    assert_select ".show input[type=radio][name=show]", 4
    assert_select ".show input[type=radio][checked]", 1
    assert_select "a[href='#{youtube_landing_path}']", minimum: 2
    assert_select "a[href='#{new_user_registration_path}']", minimum: 2
    assert_select "meta[name=description][content*=TikTok]"
  end

  test "the home page plays the real clips and every voice's shipped sample" do
    get root_url

    assert_select "#video .clip video[muted][loop][playsinline][poster]", 2
    assert_select ".show-panel[data-for=video] source[src*='fox-3d-animated']"
    assert_select "#video .clip:first-child source[src*='creature-battlefield']"
    assert_select ".home-hero[data-controller=landing-reel] video.home-hero-bg[muted][loop][playsinline][preload=none][aria-hidden=true]"
    assert_select ".home-hero-bg source[src*='home-hero'][type='video/mp4']"
    assert_select "#voice .home-voice", Ai::SpeechGenerator::VOICES.size
    Ai::SpeechGenerator::VOICES.each_key { |name| assert_select "#voice button[data-src='/voice_samples/#{name}.mp3']" }
    assert_select "#image .home-looks img[src*='looks/']", 8 - LandingHelper::ANIMATED_LOOKS.size
    LandingHelper::ANIMATED_LOOKS.each { |look| assert_select "#image .home-looks video source[src*='look-#{look}']" }
    assert_select "#video .home-film-shots video[muted][loop][playsinline][poster]", LandingHelper::FILM_SHOTS.size
    assert_select "#formats .home-shape video[muted][loop]", 3
  end

  test "the home page shows no costs and promises no earnings" do
    get root_url

    assert_no_match(/\$\d/, response.body)
    assert_no_match(/\d+ credits?\b/, response.body)
    assert_no_match(/guarantee|passive income|\bearn \$/i, response.body)
  end

  test "neither page lists a sacred figures rule" do
    [ root_url, youtube_landing_url ].each do |url|
      get url
      assert_no_match "Respect for sacred figures", response.body
      assert_no_match "never shown, in any style", response.body
    end
  end

  test "both pages play a finished video with sound, only when pressed, with its credits beside it" do
    sample = LandingHelper::SAMPLE_VIDEO
    { root_url => "#youtube", youtube_landing_url => "#watch" }.each do |url, section|
      get url

      assert_select "#{section} .sample video[controls][playsinline][preload=none][poster*=?]", sample.file
      assert_select "#{section} .sample video:not([muted])"
      assert_select "#{section} .sample source[src*=?][type='video/mp4']", sample.file
      assert_select "#{section} .sample-credits li", sample.credits.size
      sample.credits.select(&:license).each { |credit| assert_select "#{section} .sample-credits li", text: /#{Regexp.escape(credit.license)}/ }
    end
    assert Rails.root.join("app/assets/videos/#{sample.file}.mp4").exist?
  end

  test "each example's picture says it's a sample of the look, not a frame from that video" do
    get youtube_landing_url

    LandingHelper::EXAMPLES.each do |example|
      assert_select "[data-example=#{example.key}] .ex-frame figcaption",
                    text: "Sample of the #{Ai::ImageGenerator::LOOKS.fetch(example.look)} look, not a frame from this video"
    end
  end

  test "the menu marks the page you're on" do
    get root_url
    assert_select ".nav-links a[aria-current=page]", text: "Home"

    get youtube_landing_url
    assert_select ".nav-links a[aria-current=page]", text: "Faceless YouTube"

    get pricing_url
    assert_select ".nav-links a[aria-current=page]", text: "Pricing"
  end
end
