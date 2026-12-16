require "test_helper"

class MediaControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    sign_in @user
  end

  def made(kind, prompt, status: "ready", options: {})
    creation = @user.creations.create!(kind: kind, model_key: CreationModels.for(kind).first.key, prompt: prompt, status: status,
                                       options: options)
    creation.file.attach(io: StringIO.new("x"), filename: "file", content_type: "application/octet-stream") if status == "ready"
    creation
  end

  test "lists the user's finished clips, images and voice-overs by kind, with counts" do
    made("image", "A lighthouse at dawn", options: { "style" => "photo", "size" => "1536x1024" })
    made("speech", "Tides follow the moon.", options: { "voice" => "michael", "speed" => 1.0 })
    made("video", "Cavalry at dawn", options: { "style" => "cinematic", "shape" => "landscape", "duration" => 5, "resolution" => "720p" })
    made("image", "Still being made", status: "processing", options: { "style" => "photo", "size" => "1536x1024" })
    users(:two).creations.create!(kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "Someone else's", status: "ready",
                                  options: { "style" => "photo", "size" => "1536x1024" })

    get media_url

    assert_response :success
    assert_select "#media-video", text: /Videos · 1/
    assert_select "#media-image", text: /Images · 1/
    assert_select "#media-speech", text: /Voice-overs · 1/
    assert_match "A lighthouse at dawn", response.body
    assert_no_match(/Still being made|Someone else's/, response.body)
    assert_select "#sidebar a[aria-current=page]", text: "My media"

    get media_url(kind: "speech")
    assert_select "#media-image", count: 0
    assert_select "#media-speech"
  end

  test "an empty library points to the studios" do
    get media_url

    assert_select "a[href=?]", creations_path("video"), text: /Video studio/
  end

  test "joined films are listed with their own filter" do
    film = Film.start!(@user)
    film.update!(title: "Desert ride", status: :ready, duration_ms: 15_000)
    film.file.attach(io: StringIO.new("mp4"), filename: "film.mp4", content_type: "video/mp4")

    get media_url
    assert_select "#media-film", text: /Films\s+· 1/
    assert_select "##{dom_id(film, :media)}", text: /Desert ride.*15 s/m
    assert_select "nav a[href=?]", media_path(kind: "film"), text: /Films\s+1/

    get media_url(kind: "film")
    assert_select "##{dom_id(film, :media)}"
    assert_select "#media-video", 0
  end
end
