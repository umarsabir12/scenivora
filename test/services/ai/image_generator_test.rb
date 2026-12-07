require "test_helper"

class Ai::ImageGeneratorTest < ActiveSupport::TestCase
  class FakeImages
    attr_reader :parameters

    def initialize(response: nil, error: nil)
      @response = response
      @error = error
    end

    def generate(parameters:)
      @parameters = parameters
      raise @error if @error

      @response
    end
  end

  FakeClient = Struct.new(:images)

  PNG = "\x89PNG fake bytes".b

  def response(usage: { "input_tokens" => 100, "input_tokens_details" => { "text_tokens" => 100, "image_tokens" => 0 },
                        "output_tokens" => 1_000 })
    { "data" => [ { "b64_json" => Base64.strict_encode64(PNG) } ], "usage" => usage }
  end

  def generator_with(images)
    Ai::ImageGenerator.new(provider: "openai", model: "gpt-image-1-mini", client: FakeClient.new(images))
  end

  test "OpenAI images are made on gpt-image-2.6-flare, priced from its token rates" do
    images = FakeImages.new(response: response)
    result = Ai::ImageGenerator.new(provider: "openai", client: FakeClient.new(images)).call(prompt: "A lighthouse")

    assert_equal "gpt-image-2.6-flare", images.parameters[:model]
    # 100 text tokens at $5/M + 1,000 image tokens out at $30/M
    assert_equal BigDecimal("0.0305"), result.cost_usd
  end

  test "a YouTube thumbnail is 16:9 and may carry the quoted title, in any look" do
    images = FakeImages.new(response: response)
    generator_with(images).call(prompt: 'A king at a radio microphone, "He Gave Up a Throne"', style: "cinematic",
                                size: Ai::ImageGenerator::THUMBNAIL_SIZE)

    sent = images.parameters
    assert_equal "1536x864", sent[:size]
    assert_includes sent[:prompt], Ai::ImageGenerator::THUMBNAIL_RULES
    assert_includes sent[:prompt], "\"He Gave Up a Throne\""
    assert_not_includes sent[:prompt], "No text, captions"

    images = FakeImages.new(response: response)
    generator_with(images).call(prompt: "A happy dog", style: "cartoon", size: Ai::ImageGenerator::THUMBNAIL_SIZE)
    assert_not_includes images.parameters[:prompt], "Never draw words"
    assert_not images.parameters[:prompt].start_with?(Ai::ImageGenerator::WORDLESS_LEAD)
  end

  test "realistic looks go to REALISTIC_IMAGE_PROVIDER when set, else with the rest to IMAGE_PROVIDER" do
    previous = ENV.to_h.slice("IMAGE_PROVIDER", "REALISTIC_IMAGE_PROVIDER")
    ENV["IMAGE_PROVIDER"] = "runware"
    ENV.delete("REALISTIC_IMAGE_PROVIDER")

    provider = ->(style) { Ai::ImageGenerator.for_style(style).instance_variable_get(:@provider).class::NAME }
    assert_equal %w[runware runware runware], %w[photo cinematic vintage].map(&provider)
    assert_equal %w[runware runware runware], %w[stickman watercolor custom].map(&provider)

    ENV["REALISTIC_IMAGE_PROVIDER"] = "openai"
    assert_equal "openai", provider.call("photo")
    assert_equal "runware", provider.call("stickman")
  ensure
    %w[IMAGE_PROVIDER REALISTIC_IMAGE_PROVIDER].each { |key| previous.key?(key) ? ENV[key] = previous[key] : ENV.delete(key) }
  end

  test "returns the decoded image and the cost from the token usage" do
    result = generator_with(FakeImages.new(response: response)).call(prompt: "An empty boxing gym at dawn")

    assert_equal PNG, result.image
    assert_equal "image/png", result.content_type
    # 100 text tokens at $2.00/M + 1,000 image tokens at $8.00/M
    assert_equal BigDecimal("0.0082"), result.cost_usd
  end

  test "sends the model, a landscape size, and the prompt with the safety rules" do
    images = FakeImages.new(response: response)

    generator_with(images).call(prompt: "An empty boxing gym at dawn")

    assert_equal "gpt-image-1-mini", images.parameters[:model]
    assert_equal "1536x1024", images.parameters[:size]
    assert images.parameters[:prompt].start_with?("An empty boxing gym at dawn")
    assert_includes images.parameters[:prompt], "No text, captions"
  end

  test "a photo of a place gets no talk of people, so none are added" do
    images = FakeImages.new(response: response)

    generator_with(images).call(prompt: "An empty boxing gym at dawn")

    assert_no_match(/people|face/i, images.parameters[:prompt])
  end

  test "made-up people may show their faces but must look like no one real" do
    images = FakeImages.new(response: response)

    generator_with(images).call(prompt: "Ottoman cavalry charging across a plain at dawn")

    assert_includes images.parameters[:prompt], "looks like no real or famous individual"
    assert_no_match(/faces away|recognizable face/, images.parameters[:prompt])
  end

  test "a character is named first and its picture sent along; it isn't told the people are made up" do
    provider = Class.new do
      attr_reader :prompt, :references

      def model = "bfl:flux@3.1-image"
      def generate(prompt:, shape:, references: [])
        @prompt = prompt
        @references = references
        [ "jpg", "image/jpeg", BigDecimal("0.015") ]
      end
    end.new
    provider.class.const_set(:NAME, "runware")
    character = Struct.new(:name, :reference_uris).new("Old Captain", [ "data:image/jpeg;base64,AAA", "data:image/jpeg;base64,BBB" ])
    generator = Ai::ImageGenerator.new(provider: "runware")
    generator.instance_variable_set(:@provider, provider)

    generator.call(prompt: "He steers through a storm at night", character: character)

    assert provider.prompt.start_with?("The main person is the one in the reference pictures: keep the same face")
    # The name stays out: "goku footballer" got every image refused by FLUX's moderation (2026-12-04).
    assert_not_includes provider.prompt, "Old Captain"
    assert_equal [ "data:image/jpeg;base64,AAA", "data:image/jpeg;base64,BBB" ], provider.references
    assert_no_match(/looks like no real/, provider.prompt)
  end

  test "a real person's scene may show faces and isn't told the people are made up" do
    images = FakeImages.new(response: response)

    generator_with(images).call(prompt: "A boxer tapes his hands in a dressing room", real_person: true)
    assert_no_match(/faces away|recognizable face|looks like no real/, images.parameters[:prompt])

    generator_with(images).call(prompt: "The rescued crew on the deck of a tug", style: "illustration", real_person: true)
    assert_no_match(/recognizable face/, images.parameters[:prompt])
    assert_includes images.parameters[:prompt], "oil-painting style"

    generator_with(images).call(prompt: "Riders cross the desert", style: "no_face", real_person: true)
    assert_includes images.parameters[:prompt], "no face is ever visible", "Islamic topics still hide every face"
  end

  test "an empty response raises a clear error" do
    images = FakeImages.new(response: { "data" => [] })

    error = assert_raises(Ai::Error) { generator_with(images).call(prompt: "x") }
    assert_equal "Provider returned no image", error.message
  end

  test "provider errors become Ai::Error" do
    images = FakeImages.new(error: Faraday::BadRequestError.new("rejected by safety system"))

    assert_raises(Ai::Error) { generator_with(images).call(prompt: "x") }
  end

  test "illustration style asks for a painting, not a photo" do
    images = FakeImages.new(response: response)

    generator_with(images).call(prompt: "Jinnah addressing a crowd in 1940", style: "illustration")

    assert_includes images.parameters[:prompt], "oil-painting style"
    assert_includes images.parameters[:prompt], "never a photograph"
    assert_not_includes images.parameters[:prompt], "Photorealistic"
  end

  test "an unknown style is refused" do
    assert_raises(ArgumentError) { generator_with(FakeImages.new(response: response)).call(prompt: "x", style: "3d") }
  end

  test "the no_face style never shows a face and the no_figure style shows no people" do
    images = FakeImages.new(response: response)
    generator_with(images).call(prompt: "Cavalry crossing a desert ridge at dawn", style: "no_face")
    assert_includes images.parameters[:prompt], "no face is ever visible"
    assert_includes images.parameters[:prompt], "calligraphy"

    generator_with(images).call(prompt: "The city of Medina at dusk", style: "no_figure")
    assert_includes images.parameters[:prompt], "no people in it at all"
  end

  test "the result names the provider and model that made the image" do
    result = generator_with(FakeImages.new(response: response)).call(prompt: "A lighthouse")

    assert_equal "openai", result.provider
    assert_equal "gpt-image-1-mini", result.model
  end

  test "an unknown provider is refused" do
    assert_raises(ArgumentError) { Ai::ImageGenerator.new(provider: "nobody") }
  end

  test "a portrait or square size can be asked for, and an unknown one is refused" do
    images = FakeImages.new(response: response)

    generator_with(images).call(prompt: "A lighthouse", size: "1024x1536")
    assert_equal "1024x1536", images.parameters[:size]

    assert_raises(ArgumentError) { generator_with(images).call(prompt: "A lighthouse", size: "4000x4000") }
  end

  test "every look adds its own style and keeps the safety rules" do
    images = FakeImages.new(response: response)

    { "cinematic" => "Cinematic film still", "vintage" => "vintage archive photograph",
      "watercolor" => "ink-and-watercolour" }.each do |look, phrase|
      generator_with(images).call(prompt: "Riders crossing a river", style: look)
      assert_includes images.parameters[:prompt], phrase
      assert_includes images.parameters[:prompt], "No text, captions"
      assert_includes images.parameters[:prompt], "looks like no real or famous individual"
    end
  end

  test "the drawn looks keep one style and the safety rules, and the whiteboard writes nothing" do
    images = FakeImages.new(response: response)

    Ai::ImageGenerator::DRAWN_LOOKS.each do |look|
      generator_with(images).call(prompt: "Riders crossing a river", style: look)
      assert_includes images.parameters[:prompt], Ai::ImageGenerator::SAME_STYLE, look
      assert_includes images.parameters[:prompt], "No text, captions", look
      assert_includes images.parameters[:prompt], "looks like no real or famous individual", look
    end
    generator_with(images).call(prompt: "A heart pumping blood", style: "whiteboard")
    assert_includes images.parameters[:prompt], "No words, letters or numbers anywhere"
    # Named, they were drawn: blank flags, bubbles, calendars and checklists in most whiteboard
    # pictures of projects 53 and 54.
    assert_no_match(/flags?|banners?|speech bubble|calendar|checklist|note|icons?|arrows?|diagram/i, images.parameters[:prompt])

    generator_with(images).call(prompt: "Riders carrying a flag across a river", style: "whiteboard")
    assert_includes images.parameters[:prompt], Ai::ImageGenerator::FLAG_RULE
  end

  test "a whiteboard picture is the drawing itself, never a photo of a board in a room (project 51)" do
    images = FakeImages.new(response: response)

    generator_with(images).call(prompt: "A modern apartment with spacious rooms", style: "whiteboard")

    assert images.parameters[:prompt].start_with?("Wordless hand-drawn black marker sketch on plain white paper:")
    assert_includes images.parameters[:prompt], "Never a photo of a whiteboard"
    assert_not_includes images.parameters[:prompt], "white board"
  end

  test "a drawn look is also named before the subject, and a photo look is not" do
    images = FakeImages.new(response: response)

    generator_with(images).call(prompt: "A man thinking at his desk", style: "stickman")
    assert images.parameters[:prompt].start_with?("Wordless stick-figure drawing, every person drawn with thin single black lines: A man thinking at his desk")
    assert_includes images.parameters[:prompt], "No words, letters or numbers anywhere"

    generator_with(images).call(prompt: "A man thinking at his desk", style: "custom", custom_style: "Paper cut-out")
    assert images.parameters[:prompt].start_with?("Wordless illustration in the style described below: A man thinking")

    generator_with(images).call(prompt: "A man thinking at his desk", style: "photo")
    assert images.parameters[:prompt].start_with?("A man thinking at his desk")
  end

  test "the user's own style is used in words, still under the safety rules" do
    images = FakeImages.new(response: response)

    generator_with(images).call(prompt: "A woman reading", style: "custom", custom_style: "Paper   cut-out collage" + "x" * 300,
                                real_person: true)
    prompt = images.parameters[:prompt]
    assert_includes prompt, "In this style: Paper cut-out collage"
    assert_operator prompt.length, :<, 900, "the style text is capped"
    assert_includes prompt, "No text, captions"

    assert_raises(ArgumentError) { generator_with(images).call(prompt: "A woman reading", style: "custom") }
  end
end
