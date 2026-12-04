require "test_helper"

class CreationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @user.update!(credits_balance: 10)
    sign_in @user
  end

  def speech_params(prompt: "Hello there.", voice: "onyx", speed: "1.0")
    { creation: { model_key: "openai-tts-1", prompt: prompt, options: { voice: voice, speed: speed } } }
  end

  test "text to speech shows the model picker, voices and the user's past results" do
    @user.creations.create!(kind: "speech", model_key: "openai-tts-1", prompt: "An older one", status: "failed",
                            error: "Boom", options: { "voice" => "alloy", "speed" => 1.0 })

    get creations_url("speech")

    assert_response :success
    assert_select "h1", /Give it a voice/i
    steps = css_select("form p.studio-mono").map(&:text).grep(/\A0\d —/).map(&:squish)
    assert_equal [ "01 — The script", "02 — Voice", "03 — Speed", "04 — Engine the AI model that reads it" ], steps
    assert_select "[data-speech-studio-target=voiceRowName]", "alloy"
    assert_select "[data-key=openai-tts-1]" do
      assert_select "input[type=radio][name=?][checked]", "creation[model_key]"
      assert_select "span", text: "Standard voice · TTS-1"
      assert_select "span", text: /1 credit per 1,000 characters/
    end
    assert_select "#history-heading", "Your voice-overs"
    assert_select "button[data-action='speech-studio#play'][data-voice]", count: Ai::SpeechGenerator::VOICES.size
    assert_select "input[type=radio][name=?]", "creation[options][voice]", count: Ai::SpeechGenerator::VOICES.size
    assert_select "li", text: /An older one/
  end

  test "there is no Write text tool" do
    get "/create/text"

    assert_response :not_found
  end

  test "an unknown tool is not found" do
    get "/create/podcast"

    assert_response :not_found
  end

  test "generating charges credits per started 1,000 characters and queues the job" do
    assert_enqueued_with(job: GenerateCreationJob) do
      post creations_url("speech"), params: speech_params(prompt: "a" * 1_500)
    end

    creation = @user.creations.last
    assert_redirected_to creations_url("speech")
    assert_equal 2, creation.credits_charged
    assert_equal 8, @user.reload.credits_balance
    assert_equal({ "voice" => "onyx", "speed" => "1.0" }, creation.options)
    assert_equal "create_speech", @user.credit_transactions.last.reason
  end

  test "not enough credits charges nothing and says so" do
    @user.update!(credits_balance: 1)

    assert_no_enqueued_jobs do
      post creations_url("speech"), params: speech_params(prompt: "a" * 2_500)
    end

    assert_equal "You don't have enough credits for this. You have 1.", flash[:alert]
    assert_equal 1, @user.reload.credits_balance
    assert_equal 0, @user.creations.count
  end

  test "an unknown voice or model is refused before charging" do
    post creations_url("speech"), params: speech_params(voice: "darth")
    assert_equal "Choose a voice", flash[:alert]

    post creations_url("speech"), params: speech_params.deep_merge(creation: { model_key: "nope" })
    assert_match "isn't offered", flash[:alert]

    assert_equal 10, @user.reload.credits_balance
    assert_equal 0, @user.creations.count
  end

  test "the sidebar links each tool by its studio name, with no Write text" do
    get creations_url("speech")

    assert_select "a[href=?][aria-current=page]", creations_path("speech"), text: /Text to speech/
    assert_select "#sidebar a", text: "Video studio"
    assert_select "#sidebar a", text: "Image studio"
    assert_select "#sidebar", text: /Write text/, count: 0
  end

  def image_params(style: "photo", size: "1024x1024")
    { creation: { model_key: "openai-gpt-image-1-mini", prompt: "A lighthouse at dawn", options: { style: style, size: size } } }
  end

  test "create image shows the model by name with its price, styles and sizes" do
    get creations_url("image")

    assert_select "h1", /Make an AI image/i
    steps = css_select("form p.studio-mono").map(&:text).grep(/\A0\d —/).map(&:squish)
    assert_equal [ "01 — Describe the picture", "02 — Character optional: keep the same person", "03 — Look", "04 — Shape",
                   "05 — Engine the AI model that makes it" ], steps
    assert_select "details summary [data-image-studio-target=lookName]", "Documentary photo"
    assert_select "[data-image-studio-target=engineCard]", CreationModels.for("image").size
    assert_select "[data-key=openai-gpt-image-1-mini]" do
      assert_select "input[type=radio][name=?][checked]", "creation[model_key]"
      assert_select "span", text: "GPT Image 2.6 Flare"
      assert_select "span", text: "Best at text"
      assert_select "span", text: "10"
    end
    assert_select "[data-key=runware-flux-3-klein] span", text: "FLUX 3 Klein (Black Forest Labs)"
    # The console and the monitor sit side by side: the monitor is the form's own second column (an
    # extra </div> in the engine cards once pushed it under the console).
    assert_select "form#creation_form > aside", 1
    assert_select "#history-heading", "Your images"
    assert_select "[data-image-studio-target=total]", text: "10"
    assert_select "input[type=radio][name=?][value='1536x864']", "creation[options][size]"
    assert_select "span", text: "YouTube thumbnail"
    assert_select "input[type=radio][name=?]", "creation[options][style]", count: Creation::IMAGE_STYLES.size
    assert_select "input[type=radio][name=?]", "creation[options][size]", count: Creation::IMAGE_SIZES.size
  end

  test "an image costs its flat credit price" do
    @user.update!(credits_balance: 20)
    assert_enqueued_with(job: GenerateCreationJob) { post creations_url("image"), params: image_params }

    assert_equal 10, @user.creations.last.credits_charged
    assert_equal 10, @user.reload.credits_balance
  end

  test "an unknown image size is refused before charging" do
    post creations_url("image"), params: image_params(size: "4000x4000")

    assert_equal "Choose a size", flash[:alert]
    assert_equal 10, @user.reload.credits_balance
  end

  test "a finished image shows with a download" do
    creation = @user.creations.create!(kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "A lighthouse",
                                       status: "ready", options: { "style" => "illustration", "size" => "1024x1536" })
    creation.file.attach(io: StringIO.new("\x89PNG".b), filename: "image.png", content_type: "image/png")

    get creations_url("image")

    assert_select "img[alt=?]", "A lighthouse"
    assert_select "a", text: "Download PNG"
    assert_select "li", text: "Oil painting"
    assert_select "li", text: "Portrait · 1024x1536"
  end

  test "a failed image offers to try again with the same settings" do
    creation = @user.creations.create!(kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "A lighthouse at dusk",
                                       status: "failed", error: "Image generation failed: busy",
                                       options: { "style" => "illustration", "size" => "1024x1024" })

    get creations_url("image")
    assert_select "a[href=?]", creations_path("image", from: creation.id, anchor: "creation_form"), text: "Try again"

    get creations_url("image", from: creation.id)
    assert_select "form#creation_form textarea[name=?]", "creation[prompt]", text: "A lighthouse at dusk"
    assert_select "input[type=radio][name=?][value=illustration][checked]", "creation[options][style]"
    assert_select "input[type=radio][name=?][value='1024x1024'][checked]", "creation[options][size]"
  end

  test "a failed result can be removed, a finished one can't" do
    failed = @user.creations.create!(kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "Refused", status: "failed",
                                     error: "Image generation failed: safety", options: { "style" => "photo", "size" => "1536x1024" })
    usage = ApiUsage.create!(creation: failed, provider: "openai", operation: "image", units: 1, cost_usd: 0.01)
    ready = @user.creations.create!(kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "Made", status: "ready",
                                    options: { "style" => "photo", "size" => "1536x1024" })

    get creations_url("image")
    assert_select "form[action=?] button", creation_path("image", failed), text: "Remove"
    assert_select "form[action=?]", creation_path("image", ready), count: 0

    assert_difference -> { Creation.count }, -1 do
      delete creation_url("image", failed)
    end
    assert_redirected_to creations_path("image")
    # Its cost record stays the user's.
    assert_equal @user.id, usage.reload.user_id

    assert_no_difference -> { Creation.count } do
      delete creation_url("image", ready)
    end
    assert_redirected_to creations_path("image")
  end

  def character_jpeg = { io: StringIO.new("\xFF\xD8jpeg".b), filename: "c.jpg", content_type: "image/jpeg" }

  test "an image can be saved as a character, then picked for a new image" do
    @user.update!(credits_balance: 20)
    image = @user.creations.create!(kind: "image", model_key: "runware-flux-3-1", prompt: "An old fisherman", status: "ready",
                                    options: { "style" => "photo", "size" => "1536x1024" })
    image.file.attach(character_jpeg)

    get creations_url("image")
    assert_select "form[action=?] input[name=creation_id][value=?]", characters_path, image.id.to_s

    assert_difference -> { @user.characters.count }, 1 do
      post characters_url, params: { creation_id: image.id, name: "Old Captain" }
    end
    character = @user.characters.last
    assert_redirected_to creations_path("image", character: character.id, anchor: "creation_form")

    follow_redirect!
    assert_select "input[type=radio][name=?][value=?][checked]", "creation[character_id]", character.id.to_s
    assert_select "[data-image-studio-target=characterName]", "Old Captain"
    assert_select "[data-key=runware-flux-3-1][data-references=true] input[checked]"
    assert_select "[data-key=openai-gpt-image-1-mini][data-references=false]"

    post creations_url("image"), params: { creation: { model_key: "runware-flux-3-1", prompt: "At the wheel in a storm", character_id: character.id,
                                                       options: { style: "photo", size: "1536x1024" } } }
    assert_equal character, @user.creations.recent.first.character
  end

  test "a character can be added from an uploaded picture and removed, keeping its images" do
    assert_difference -> { @user.characters.count }, 1 do
      post characters_url, params: { name: "Nurse", picture: fixture_file_upload("scene.png", "image/png") }
    end
    character = @user.characters.last
    image = @user.creations.create!(kind: "image", model_key: "runware-flux-3-1", prompt: "On a ward", status: "ready", character: character,
                                    options: { "style" => "photo", "size" => "1536x1024" })

    get creations_url("image")
    assert_select "form#delete_character_#{character.id}[action=?]", character_path(character)

    delete character_url(character)
    assert_not Character.exists?(character.id)
    assert Creation.exists?(image.id)
    assert_nil image.reload.character
  end

  test "another user's character can't be used, saved from or removed" do
    @user.update!(credits_balance: 20)
    other = users(:two).characters.create!(name: "Theirs", picture: character_jpeg)
    theirs = users(:two).creations.create!(kind: "image", model_key: "runware-flux-3-1", prompt: "Not yours", status: "ready",
                                           options: { "style" => "photo", "size" => "1536x1024" })
    theirs.file.attach(character_jpeg)

    post creations_url("image"), params: { creation: { model_key: "runware-flux-3-1", prompt: "At sea", character_id: other.id,
                                                       options: { style: "photo", size: "1536x1024" } } }
    assert_nil @user.creations.recent.first.character

    assert_no_difference -> { Character.count } do
      post characters_url, params: { creation_id: theirs.id, name: "Stolen" }
    end

    delete character_url(other)
    assert_response :not_found
    assert Character.exists?(other.id)
  end

  test "another user's failed result can't be removed" do
    other = users(:two).creations.create!(kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "Not yours", status: "failed",
                                          options: { "style" => "photo", "size" => "1536x1024" })

    assert_no_difference -> { Creation.count } do
      delete creation_url("image", other)
    end
    assert_response :not_found
  end

  test "another user's result can't fill the form" do
    other = users(:two).creations.create!(kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "Someone else's idea",
                                          status: "ready", options: { "style" => "photo", "size" => "1024x1024" })

    get creations_url("image", from: other.id)

    assert_response :success
    assert_select "textarea[name=?]", "creation[prompt]", text: ""
  end

  def video_params(duration: "5", resolution: "720p", model_key: "runware-flux-3-video", **extra)
    { creation: { model_key: model_key, prompt: "Cavalry charging at dawn",
                  options: { style: "cinematic", shape: "landscape", duration: duration, resolution: resolution, sound: "1" } }.merge(extra) }
  end

  test "create video charges each engine's credits per second at the chosen quality" do
    @user.update!(credits_balance: 1_000)

    assert_enqueued_with(job: GenerateCreationJob) { post creations_url("video"), params: video_params(duration: "10", resolution: "1080p") }
    creation = Creation.order(:id).last
    assert_equal 580, creation.credits_charged
    assert_equal [ 10, "1080p", true ], [ creation.duration, creation.resolution, creation.sound? ]

    post creations_url("video"), params: video_params(duration: "30", resolution: "480p", model_key: "runware-wan-3")
    assert_equal 300, Creation.order(:id).last.credits_charged

    post creations_url("video"), params: video_params(duration: "15", resolution: "768p", model_key: "runware-minimax-h3-lite")
    assert_equal 120, Creation.order(:id).last.credits_charged
    assert_equal 0, @user.reload.credits_balance
  end

  test "a length or quality the engine doesn't offer is refused before charging" do
    @user.update!(credits_balance: 500)

    post creations_url("video"), params: video_params(duration: "7")
    assert_equal "This engine doesn't make 7-second clips", flash[:alert]

    post creations_url("video"), params: video_params(duration: "20", model_key: "runware-minimax-h3-lite")
    assert_equal "This engine doesn't make 20-second clips and This engine doesn't offer 720p", flash[:alert]
    assert_equal 500, @user.reload.credits_balance
  end

  test "Animate starts a video from an image result, and only from the user's own" do
    @user.update!(credits_balance: 500)
    image = @user.creations.create!(kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "Riders at dawn", status: "ready",
                                    options: { "style" => "cinematic", "size" => "1536x1024" })
    image.file.attach(io: StringIO.new("\xFF\xD8jpeg".b), filename: "image.jpg", content_type: "image/jpeg")

    get creations_url("video", animate: image.id)
    assert_select "input[type=hidden][name=?][value=?]", "creation[start_from]", image.id.to_s

    post creations_url("video"), params: video_params(start_from: image.id)
    assert_equal image.file.blob, Creation.order(:id).last.input_image.blob

    other = users(:two).creations.create!(kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "Not yours", status: "ready",
                                          options: { "style" => "photo", "size" => "1536x1024" })
    other.file.attach(io: StringIO.new("\xFF\xD8jpeg".b), filename: "other.jpg", content_type: "image/jpeg")
    post creations_url("video"), params: video_params(start_from: other.id)
    assert_not Creation.order(:id).last.input_image.attached?
  end

  test "a starting picture can be uploaded, and only as an image" do
    @user.update!(credits_balance: 500)
    upload = Rack::Test::UploadedFile.new(StringIO.new("\xFF\xD8jpeg".b), "image/jpeg", true, original_filename: "start.jpg")

    post creations_url("video"), params: video_params(input_image: upload)
    assert @user.creations.last.input_image.attached?

    text = Rack::Test::UploadedFile.new(StringIO.new("hello"), "text/plain", original_filename: "notes.txt")
    post creations_url("video"), params: video_params(input_image: text)
    assert_equal "The starting image must be a JPEG, PNG or WebP", flash[:alert]
  end

  class FakeEnhancer
    attr_reader :options

    def initialize(error: nil)
      @error = error
    end

    def call(**options)
      raise @error if @error

      @options = options
      Ai::PromptEnhancer::Result.new(prompt: "Cavalry thunder across the plain as the camera tracks behind.", provider: "openai",
                                     model: "gpt-4o-mini", cost_usd: BigDecimal("0.00018"))
    end
  end

  test "AI Enhance returns the rewritten shot and records its cost against the user, charging no credits" do
    enhancer = FakeEnhancer.new

    with_stubbed_new(Ai::PromptEnhancer, enhancer) do
      post enhance_creation_prompt_url("video"), params: { prompt: "cavalry charge", duration: "10", shape: "portrait",
                                                           starts_from_picture: "true" }, as: :json
    end

    assert_response :success
    assert_equal "Cavalry thunder across the plain as the camera tracks behind.", response.parsed_body["prompt"]
    assert_equal({ prompt: "cavalry charge", duration: 10, shape: "portrait", starts_from_picture: true, narration: "", previous_scene: "" },
                 enhancer.options)
    usage = @user.api_usages.sole
    assert_equal [ "enhance_prompt", BigDecimal("0.00018") ], [ usage.operation, usage.cost_usd ]
    assert_equal 10, @user.reload.credits_balance
  end

  test "AI Enhance on a film shot writes the scene from the narration alone, with the shot before" do
    enhancer = FakeEnhancer.new

    with_stubbed_new(Ai::PromptEnhancer, enhancer) do
      post enhance_creation_prompt_url("video"), params: { prompt: "", narration: "For three days they held the pass.",
                                                           previous_scene: "Hoplites lock shields", duration: "5", shape: "landscape" }, as: :json
    end

    assert_response :success
    assert_equal [ "", "For three days they held the pass.", "Hoplites lock shields" ], enhancer.options.values_at(:prompt, :narration, :previous_scene)
  end

  test "AI Enhance needs some text, works only for video, and says so when the provider fails" do
    post enhance_creation_prompt_url("video"), params: { prompt: "  " }, as: :json
    assert_response :unprocessable_entity

    post enhance_creation_prompt_url("image"), params: { prompt: "a lighthouse" }, as: :json
    assert_response :not_found

    with_stubbed_new(Ai::PromptEnhancer, FakeEnhancer.new(error: Ai::Error.new("Text generation failed: busy"))) do
      post enhance_creation_prompt_url("video"), params: { prompt: "cavalry charge" }, as: :json
    end
    assert_response :bad_gateway
    assert_equal "AI Enhance isn't available right now. Your text is unchanged.", response.parsed_body["error"]
    assert_empty @user.api_usages
  end

  test "the video form has the AI Enhance button" do
    get creations_url("video")

    assert_select "[data-controller=prompt-enhance][data-prompt-enhance-url-value=?]", enhance_creation_prompt_path("video")
    assert_select "button[data-action='prompt-enhance#enhance']", text: /AI Enhance/
  end

  test "each engine card names its model and prices the picked settings, or the nearest it offers" do
    get creations_url("video", from: @user.creations.create!(kind: "video", model_key: "runware-wan-3", prompt: "Dunes", status: "failed",
                                                             options: { "style" => "photo", "shape" => "landscape", "duration" => 20, "resolution" => "720p" }).id)

    assert_select "input[type=radio][name='creation[model_key]'][value=runware-wan-3][checked]"
    { "runware-flux-3-video" => [ "FLUX 3 Video", "680", "34/s at 720p" ],
      "runware-wan-3" => [ "Wan 3.0", "400", "20/s at 720p" ],
      "runware-ltx-2-3-fast" => [ "LTX-2.3 Fast", "120", "6/s at 576p" ],
      "runware-minimax-h3-lite" => [ "MiniMax H3 Lite", "120", "8/s at 768p · 15 s max" ] }.each do |key, (product, price, rate)|
      assert_select "[data-key=?]", key do
        assert_select "span", text: product
        assert_select "[data-price]", text: price
        assert_select "[data-rate]", text: rate
      end
    end
    assert_select "[data-video-studio-target=engine]", text: "Balanced · Wan 3.0"
    assert_select "[data-video-studio-target=breakdown]", text: "20 s × 20 credits/s at 720p"
  end
end
