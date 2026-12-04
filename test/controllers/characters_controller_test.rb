require "test_helper"

class CharactersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @user.update!(credits_balance: 20)
    sign_in @user
  end

  def jpeg = { io: StringIO.new("\xFF\xD8jpeg".b), filename: "c.jpg", content_type: "image/jpeg" }

  test "the page offers to draw or upload a character, and lists them with Use in Image studio" do
    character = @user.characters.create!(name: "Old Captain", picture: jpeg)

    get characters_url

    assert_response :success
    assert_select "h1", /Your characters/i
    assert_select "form#draw_character textarea[name=description]"
    assert_select "form#draw_character", text: /5 credits/
    assert_select "input[type=file][name=picture]"
    assert_select "##{dom_id(character)}", text: /Old Captain/
    assert_select "a[href=?]", creations_path("image", character: character.id, anchor: "creation_form"), text: "Use in Image studio"
    assert_select "#sidebar a[href=?][aria-current=page]", characters_path, text: "Create characters"
  end

  test "a drawn character charges an image, makes a portrait, and gets its picture when the portrait is ready" do
    assert_difference -> { @user.characters.count } => 1, -> { @user.creations.count } => 1 do
      post characters_url, params: { name: "Old Captain", description: "A weathered fisherman, grey beard, flat cap.", style: "photo" }
    end
    character = @user.characters.last
    assert_redirected_to characters_path
    assert character.drawing?
    assert_equal 15, @user.reload.credits_balance
    portrait = character.portrait
    assert_equal [ "runware-flux-3-1", "1024x1536", "character" ], [ portrait.model_key, portrait.size, portrait.options["purpose"] ]
    assert portrait.prompt.start_with?("A weathered fisherman, grey beard, flat cap. A character reference portrait")

    get characters_url
    assert_select "##{dom_id(character)}", text: /Drawing/

    # The portrait isn't listed in Image studio.
    get creations_url("image")
    assert_select "##{dom_id(portrait)}", count: 0

    images = Struct.new(:calls) do
      def call(**kwargs)
        calls << kwargs
        Ai::ImageGenerator::Result.new(image: "\xFF\xD8jpeg".b, content_type: "image/jpeg", provider: "runware",
                                       model: "bfl:flux@3.1-image", cost_usd: BigDecimal("0.015"))
      end
    end.new([])
    with_stubbed_new(Ai::ImageGenerator, images) { GenerateCreationJob.perform_now(portrait) }

    assert character.reload.picture.attached?
    assert_not character.drawing?
    assert_equal "\xFF\xD8jpeg".b, character.picture.download
  end

  test "a character whose portrait failed can be drawn again" do
    post characters_url, params: { name: "Nurse", description: "A young nurse in blue scrubs.", style: "photo" }
    failed = @user.characters.last
    failed.portrait.update!(status: "failed", error: "Image generation failed: busy")

    get characters_url
    assert_select "##{dom_id(failed)}", text: /Couldn't draw this one/

    post retry_character_url(failed)
    assert_not Character.exists?(failed.id)
    again = @user.characters.last
    assert again.drawing?
    assert_equal "A young nurse in blue scrubs.", again.description
  end

  test "drawing needs a description and enough credits" do
    assert_no_difference -> { Character.count } do
      post characters_url, params: { name: "Nobody", description: " ", style: "photo" }
    end
    assert_equal "Describe the person", flash[:alert]

    @user.update!(credits_balance: 1)
    assert_no_difference -> { Character.count } do
      post characters_url, params: { name: "Poor", description: "A farmer.", style: "photo" }
    end
    assert_match(/enough credits/, flash[:alert])
    assert_equal 1, @user.reload.credits_balance
  end

  class FakeDescriber
    attr_reader :options

    def initialize(error: nil)
      @error = error
    end

    def call(**options)
      raise @error if @error

      @options = options
      Ai::CharacterDescriber::Result.new(description: "A weathered sea captain, white beard, navy peacoat.", provider: "openai",
                                         model: "gpt-4o-mini", cost_usd: BigDecimal("0.0001"))
    end
  end

  test "Suggest with AI writes the description from the name, free to the user, recording the cost" do
    get characters_url
    assert_select "form#draw_character[data-character-suggest-url-value=?] button", suggest_characters_path, text: /Suggest with AI/

    describer = FakeDescriber.new
    with_stubbed_new(Ai::CharacterDescriber, describer) do
      post suggest_characters_url, params: { name: "Old Captain", description: "" }, as: :json
    end

    assert_response :success
    assert_equal "A weathered sea captain, white beard, navy peacoat.", response.parsed_body["description"]
    assert_equal({ name: "Old Captain", notes: "" }, describer.options)
    usage = @user.api_usages.sole
    assert_equal [ "suggest_character", BigDecimal("0.0001") ], [ usage.operation, usage.cost_usd ]
    assert_equal 20, @user.reload.credits_balance
  end

  test "Suggest with AI needs a name, refuses sacred figures, and says so when the provider fails" do
    post suggest_characters_url, params: { name: " ", description: "" }, as: :json
    assert_response :unprocessable_content
    assert_equal "Type a name first.", response.parsed_body["error"]

    with_stubbed_new(Ai::CharacterDescriber, FakeDescriber.new(error: Ai::CharacterDescriber::Refused.new("no"))) do
      post suggest_characters_url, params: { name: "Abu Bakr" }, as: :json
    end
    assert_response :unprocessable_content
    assert_match(/never drawn/, response.parsed_body["error"])

    with_stubbed_new(Ai::CharacterDescriber, FakeDescriber.new(error: Ai::Error.new("Text generation failed: busy"))) do
      post suggest_characters_url, params: { name: "Old Captain" }, as: :json
    end
    assert_response :bad_gateway
    assert_equal 0, @user.api_usages.count
  end

  test "an image can be saved as a character" do
    image = @user.creations.create!(kind: "image", model_key: "runware-flux-3-1", prompt: "An old fisherman", status: "ready",
                                    options: { "style" => "photo", "size" => "1536x1024" })
    image.file.attach(jpeg)

    get creations_url("image")
    assert_select "form[action=?] input[name=creation_id][value=?]", characters_path, image.id.to_s

    assert_difference -> { @user.characters.count }, 1 do
      post characters_url, params: { creation_id: image.id, name: "Old Captain" }
    end
    assert_redirected_to characters_path
    assert @user.characters.last.picture.attached?
  end

  test "a character can be uploaded and removed, keeping its images" do
    post characters_url, params: { name: "Nurse", picture: fixture_file_upload("scene.png", "image/png") }
    character = @user.characters.last
    image = @user.creations.create!(kind: "image", model_key: "runware-flux-3-1", prompt: "On a ward", status: "ready", character: character,
                                    options: { "style" => "photo", "size" => "1536x1024" })

    delete character_url(character)
    assert_not Character.exists?(character.id)
    assert_nil image.reload.character
  end

  test "another user's image or character can't be saved from or removed" do
    other = users(:two).characters.create!(name: "Theirs", picture: jpeg)
    theirs = users(:two).creations.create!(kind: "image", model_key: "runware-flux-3-1", prompt: "Not yours", status: "ready",
                                           options: { "style" => "photo", "size" => "1536x1024" })
    theirs.file.attach(jpeg)

    assert_no_difference -> { Character.count } do
      post characters_url, params: { creation_id: theirs.id, name: "Stolen" }
    end
    delete character_url(other)
    assert_response :not_found
    post retry_character_url(other)
    assert_response :not_found
  end
end
