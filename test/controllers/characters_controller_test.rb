require "test_helper"

class CharactersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @user.update!(credits_balance: 20)
    sign_in @user
  end

  def jpeg = { io: StringIO.new("\xFF\xD8jpeg".b), filename: "c.jpg", content_type: "image/jpeg" }

  # A ready draft face from a "Make 4 faces" press, as the job leaves it.
  def ready_draft(session: "s1", name: "Old Captain")
    draft = @user.creations.create!(kind: "image", model_key: Character::DRAFT_MODEL, prompt: "A captain. A character reference portrait",
                                    status: "ready", options: { "style" => "photo", "size" => "1024x1536", "purpose" => Character::DRAFT,
                                                                "session" => session, "batch" => "b1", "name" => name,
                                                                "description" => "Sea captain in his 60s, grey beard." })
    draft.file.attach(jpeg)
    draft
  end

  test "My characters lists them with search, a look filter, Use, Open and a New character button" do
    drawn = Character.from_creation(@user, ready_draft, name: "Old Captain").tap(&:save!)
    uploaded = @user.characters.create!(name: "Nurse", picture: jpeg)
    @user.creations.create!(kind: "image", model_key: "runware-flux-3-1", prompt: "At sea", status: "ready", character: drawn,
                            options: { "style" => "photo", "size" => "1536x1024" })

    get characters_url

    assert_response :success
    assert_select "h1", /Characters/i
    assert_select "a[href=?]", new_character_path, text: /New character/
    assert_select "##{dom_id(drawn)}", text: /Sea captain in his 60s/
    assert_select "##{dom_id(drawn)} li", text: "Documentary photo"
    assert_select "##{dom_id(drawn)} li", text: "Used 1×"
    assert_select "##{dom_id(uploaded)} li", text: "Uploaded"
    assert_select "##{dom_id(drawn)} a[href=?]", creations_path("image", character: drawn.id, anchor: "creation_form"), text: "Use"
    assert_select "##{dom_id(drawn)} a[href=?]", character_path(drawn), text: "Open"
    assert_select "nav[aria-label='Filter by look'] a", text: "Documentary photo"
    assert_select "#sidebar a[href=?][aria-current=page]", characters_path, text: "Create characters"

    get characters_url(q: "nurse")
    assert_select "##{dom_id(uploaded)}"
    assert_select "##{dom_id(drawn)}", count: 0

    get characters_url(look: "photo")
    assert_select "##{dom_id(drawn)}"
    assert_select "##{dom_id(uploaded)}", count: 0
  end

  test "Make 4 faces charges four cheap drafts, shown only on the New character page" do
    get new_character_url
    assert_select "form#describe_character[action=?] textarea[name=description]", drafts_characters_path
    assert_select "form#describe_character button", text: /Make 4 faces · 4 credits/
    assert_select "input[type=file][name=picture]"

    assert_difference -> { @user.creations.count }, 4 do
      post drafts_characters_url, params: { session: "s1", name: "Old Captain", description: "Sea captain in his 60s.", style: "photo" }
    end
    assert_redirected_to new_character_path(session: "s1", anchor: "drafts")
    assert_equal 16, @user.reload.credits_balance
    drafts = @user.creations.character_drafts.to_a
    assert_equal [ Character::DRAFT_MODEL ], drafts.map(&:model_key).uniq
    assert_equal 1, drafts.map { |draft| draft.options["batch"] }.uniq.size
    assert drafts.first.prompt.start_with?("Sea captain in his 60s. A character reference portrait")

    get new_character_url(session: "s1")
    assert_select "#drafts [role=status]", 4
    assert_select "form#describe_character textarea[name=description]", text: "Sea captain in his 60s."
    get creations_url("image")
    drafts.each { |draft| assert_select "##{dom_id(draft)}", count: 0 }
    get media_url
    drafts.each { |draft| assert_select "##{dom_id(draft)}", count: 0 }
  end

  test "a picked draft is saved as the character, keeping its description and look" do
    draft = ready_draft

    get new_character_url(session: "s1")
    assert_select "form#pick_character input[type=radio][name=creation_id][value=?][checked]", draft.id.to_s
    assert_select "form#pick_character button[formaction=?]", drafts_characters_path, text: /More like this one · 8 credits/

    assert_difference -> { @user.characters.count }, 1 do
      post characters_url, params: { session: "s1", creation_id: draft.id, name: "Old Captain" }
    end
    assert_redirected_to characters_path
    character = @user.characters.last
    assert_equal [ "Sea captain in his 60s, grey beard.", "photo", draft ], [ character.description, character.style, character.portrait ]
  end

  test "More like this one draws the picked face from four angles, at 2 credits each" do
    draft = ready_draft

    post drafts_characters_url, params: { session: "s1", creation_id: draft.id, more: "1", name: "Old Captain",
                                          description: "Sea captain in his 60s, grey beard.", style: "photo" }

    more = @user.creations.character_drafts.where.not(id: draft.id).order(:id).to_a
    assert_equal 4, more.size
    assert_equal [ draft.id ], more.map { |entry| entry.options["like"] }.uniq
    assert_equal [ "3/4 left", "3/4 right", "Side", "Front, smiling" ], more.map { |entry| entry.options["angle"] }
    assert_includes more.third.prompt, "in side profile, facing left"
    assert_equal [ 2 ], more.map(&:credits_charged).uniq
    assert_equal 12, @user.reload.credits_balance

    get new_character_url(session: "s1")
    assert_select "form#pick_character button", text: /More like this one · 8 credits/

    images = Struct.new(:calls) do
      def call(**kwargs)
        calls << kwargs
        Ai::ImageGenerator::Result.new(image: "\xFF\xD8jpeg".b, content_type: "image/jpeg", provider: "runware",
                                       model: "bfl:flux@3-image-klein", cost_usd: BigDecimal("0.0024"))
      end
    end.new([])
    with_stubbed_new(Ai::ImageGenerator, images) { GenerateCreationJob.perform_now(more.first) }

    reference = images.calls.sole[:character]
    assert_equal "Old Captain", reference.name
    assert_equal [ "data:image/jpeg;base64,#{Base64.strict_encode64("\xFF\xD8jpeg".b)}" ], reference.reference_uris
    assert_not reference.persisted?
  end

  test "a saved face keeps its angles, which show on the card and all go along with an image" do
    front = ready_draft
    angles = [ "3/4 left", "Side" ].map do |angle|
      @user.creations.create!(kind: "image", model_key: Character::DRAFT_MODEL, prompt: "p", status: "ready",
                              options: front.options.merge("like" => front.id, "angle" => angle, "batch" => "b2")).tap { _1.file.attach(jpeg) }
    end
    other = ready_draft(name: "Someone else")

    post characters_url, params: { session: "s1", creation_id: angles.second.id, name: "Old Captain" }

    character = @user.characters.last
    assert_equal angles.second, character.portrait
    assert_equal [ "3/4 left", "Front" ], character.angles.map { |angle| angle.blob.metadata["angle"] }
    assert_equal 3, character.reference_uris.size
    assert_not_includes character.angles.map(&:blob_id), other.file.blob_id

    get characters_url
    assert_select "##{dom_id(character)} span", text: "Front"
    assert_select "##{dom_id(character)} span", text: "3/4 left"
    get character_url(character)
    assert_select "ul[aria-label='Other angles'] li", 2
  end

  test "drafts need a description and enough credits for all four" do
    assert_no_difference -> { Creation.count } do
      post drafts_characters_url, params: { session: "s1", name: "Nobody", description: " ", style: "photo" }
    end
    assert_equal "Describe the person", flash[:alert]

    @user.update!(credits_balance: 3)
    assert_no_difference -> { Creation.count } do
      post drafts_characters_url, params: { session: "s1", name: "Poor", description: "A farmer.", style: "photo" }
    end
    assert_match(/enough credits/, flash[:alert])
    assert_equal 3, @user.reload.credits_balance
  end

  test "Open shows the character with Rename, and Remove keeps its images" do
    character = @user.characters.create!(name: "Nurse", picture: jpeg)
    image = @user.creations.create!(kind: "image", model_key: "runware-flux-3-1", prompt: "On a ward", status: "ready", character: character,
                                    options: { "style" => "photo", "size" => "1536x1024" })
    image.file.attach(jpeg)

    get character_url(character)
    assert_select "h1", "Nurse"
    assert_select "form#rename[action=?]", character_path(character)
    assert_select "img[title=?]", "On a ward"

    patch character_url(character), params: { name: "Nurse Amina" }
    assert_equal "Nurse Amina", character.reload.name

    delete character_url(character)
    assert_not Character.exists?(character.id)
    assert_nil image.reload.character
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
    get new_character_url
    assert_select "form#describe_character[data-character-suggest-url-value=?] button", suggest_characters_path, text: /Suggest with AI/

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

  test "the Starter cast can be added for free, with its angles, once" do
    get characters_url
    assert_select "#starters-heading", "Starter cast"
    assert_select "[id^=starter_]", StarterCharacter.ready.size
    assert_select "#starter_doctor button[aria-label=?]", "Add Dr. Hassan to my characters", text: "Add for free"

    assert_difference -> { @user.characters.count }, 1 do
      post add_starter_characters_url(key: "doctor")
    end
    assert_redirected_to characters_path
    assert_equal 20, @user.reload.credits_balance
    character = @user.characters.last
    assert_equal [ "Dr. Hassan", "doctor", "photo" ], [ character.name, character.starter_key, character.style ]
    assert_match(/white doctor's coat/, character.description)
    assert_equal [ "3/4 left", "3/4 right", "Side", "Front, smiling" ], character.angles.map { |angle| angle.blob.metadata["angle"] }
    assert_equal 5, character.reference_uris.size

    get characters_url
    assert_select "#starter_doctor", text: /Added/
    assert_select "##{dom_id(character)} li", text: "Documentary photo"

    post add_starter_characters_url(key: "nobody")
    assert_response :not_found
  end

  test "a character can be uploaded" do
    post characters_url, params: { name: "Nurse", picture: fixture_file_upload("scene.png", "image/png") }
    assert_redirected_to characters_path
    assert_equal "image/png", @user.characters.last.picture.content_type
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
    get character_url(other)
    assert_response :not_found
    patch character_url(other), params: { name: "Mine" }
    assert_equal "Theirs", other.reload.name
  end
end
