require "test_helper"

class Ai::ImageProviders::RunwareTest < ActiveSupport::TestCase
  class FakeHttp
    attr_reader :tasks

    def initialize(body)
      @body = body
    end

    def post(tasks)
      @tasks = tasks
      [ 200, @body ]
    end
  end

  # Answers each post with the next [status, body] reply, repeating the last one.
  class SequenceHttp
    attr_reader :posts

    def initialize(*replies)
      @replies = replies
      @posts = []
    end

    def post(tasks)
      @posts << tasks
      @replies.size > 1 ? @replies.shift : @replies.first
    end
  end

  BUSY = [ 503, { "errors" => [ { "code" => "serviceUnavailable",
                                  "message" => "The service is temporarily unavailable due to high demand." } ] } ].freeze

  # Writes "trimmed:" plus the input's bytes, so a test can see the trim ran on the image.
  class FakeFfmpeg
    attr_reader :fraction

    def initialize(error: nil)
      @error = error
    end

    def trim_border(input_path, output_path, fraction:)
      raise @error if @error

      @fraction = fraction
      File.binwrite(output_path, "trimmed:".b + File.binread(input_path))
      output_path
    end
  end

  JPG = "\xFF\xD8\xFF fake bytes".b

  # The default model, whatever .env picks for the app (RUNWARE_IMAGE_MODEL).
  setup do
    @env_model = ENV.delete("RUNWARE_IMAGE_MODEL")
  end

  teardown do
    ENV["RUNWARE_IMAGE_MODEL"] = @env_model if @env_model
  end

  def image_body(cost: 0.0006)
    { "data" => [ { "taskType" => "imageInference", "imageBase64Data" => Base64.strict_encode64(JPG), "cost" => cost } ] }
  end

  def generator_with(http, ffmpeg: FakeFfmpeg.new)
    Ai::ImageGenerator.new(provider: "runware", client: http, ffmpeg: ffmpeg)
  end

  test "returns the decoded image with its border trimmed, and the cost Runware reports" do
    ffmpeg = FakeFfmpeg.new
    result = generator_with(FakeHttp.new(image_body), ffmpeg: ffmpeg).call(prompt: "An empty boxing gym at dawn")

    assert_equal "trimmed:".b + JPG, result.image
    assert_equal Ai::ImageProviders::Runware::BORDER_TRIM, ffmpeg.fraction
    assert_equal "image/jpeg", result.content_type
    assert_equal BigDecimal("0.0006"), result.cost_usd
    assert_equal "runware", result.provider
    assert_equal "runware:400@4", result.model
  end

  test "sends one klein task at a 16:9 size with the prompt and the safety rules" do
    http = FakeHttp.new(image_body)

    generator_with(http).call(prompt: "An empty boxing gym at dawn")

    task = http.tasks.sole
    assert_equal "imageInference", task[:taskType]
    assert_equal "runware:400@4", task[:model]
    assert_equal [ 1344, 768 ], [ task[:width], task[:height] ]
    assert task[:includeCost]
    assert_match(/\A\h{8}-\h{4}-4\h{3}-\h{4}-\h{12}\z/, task[:taskUUID])
    assert task[:positivePrompt].start_with?("An empty boxing gym at dawn")
    assert_includes task[:positivePrompt], "No text, captions"
  end

  test "a character's picture goes as a reference picture, and only when there is one" do
    http = FakeHttp.new(image_body)
    provider = Ai::ImageProviders::Runware.new(model: "bfl:flux@3.1-image", client: http, ffmpeg: FakeFfmpeg.new)

    provider.generate(prompt: "At the wheel", shape: :landscape, references: [ "data:image/jpeg;base64,AAA" ])
    assert_equal({ referenceImages: [ "data:image/jpeg;base64,AAA" ] }, http.tasks.sole[:inputs])

    provider.generate(prompt: "At the wheel", shape: :landscape)
    assert_not http.tasks.sole.key?(:inputs)
  end

  test "portrait and square shapes get their own sizes" do
    http = FakeHttp.new(image_body)

    generator_with(http).call(prompt: "A lighthouse", size: "1024x1536")
    assert_equal [ 768, 1344 ], http.tasks.sole.values_at(:width, :height)

    generator_with(http).call(prompt: "A lighthouse", size: "1024x1024")
    assert_equal [ 1024, 1024 ], http.tasks.sole.values_at(:width, :height)
  end

  test "an empty account stops the run as out of credits" do
    http = FakeHttp.new({ "errors" => [ { "code" => "insufficientCredits", "message" => "Insufficient credits." } ] })

    error = assert_raises(Ai::OutOfCredits) { generator_with(http).call(prompt: "x") }
    assert_equal "Image generation failed: Insufficient credits.", error.message
  end

  test "a picture refused by the model's moderation says what to change" do
    http = FakeHttp.new({ "errors" => [ { "code" => "invalidContent", "message" => "Invalid content detected. The generated content " \
                                                                                   "was flagged and rejected by Black Forest Labs's content moderation system." } ] })

    error = assert_raises(Ai::Error) { generator_with(http).call(prompt: "A man farming") }
    assert_equal "Image generation failed: #{Ai::Error::MODERATION_BLOCKED}", error.message
  end

  test "other provider errors become Ai::Error with Runware's reason" do
    http = FakeHttp.new({ "errors" => [ { "code" => "invalidPositivePrompt", "message" => "Prompt too long." } ] })

    error = assert_raises(Ai::Error) { generator_with(http).call(prompt: "x") }
    assert_not_kind_of Ai::OutOfCredits, error
    assert_equal "Image generation failed: Prompt too long.", error.message
  end

  test "a busy Runware is tried again after a wait, with a new task id" do
    http = SequenceHttp.new(BUSY, BUSY, [ 200, image_body ])
    waits = []

    result = Ai::ImageGenerator.new(provider: "runware", client: http, ffmpeg: FakeFfmpeg.new, wait: ->(s) { waits << s })
                               .call(prompt: "A lighthouse")

    assert_equal "trimmed:".b + JPG, result.image
    assert_equal 3, http.posts.size
    assert_equal 3, http.posts.map { |tasks| tasks.sole[:taskUUID] }.uniq.size
    assert_equal 2, waits.size
    assert waits.first.between?(5, 10)
    assert waits.second.between?(10, 15)
  end

  test "money held for running requests is waited out, not an empty account (project 51)" do
    held = [ 400, { "errors" => [ { "code" => "insufficientBalance", "message" => "Insufficient available balance. 3.3327 credits " \
             "are currently reserved for requests in progress, and this request needs 0.1587 credits. Please wait for those " \
             "requests to complete before submitting another request." } ] } ]
    http = SequenceHttp.new(held, [ 200, image_body ])

    result = Ai::ImageGenerator.new(provider: "runware", client: http, ffmpeg: FakeFfmpeg.new, wait: ->(_) { })
                               .call(prompt: "A lighthouse")

    assert_equal "trimmed:".b + JPG, result.image
    assert_equal 2, http.posts.size
  end

  test "a Runware that stays busy fails after four tries" do
    http = SequenceHttp.new(BUSY)

    error = assert_raises(Ai::Error) do
      Ai::ImageGenerator.new(provider: "runware", client: http, ffmpeg: FakeFfmpeg.new, wait: ->(_) { })
                        .call(prompt: "A lighthouse")
    end
    assert_equal 4, http.posts.size
    assert_includes error.message, "high demand"
  end

  test "an empty account is not tried again" do
    http = SequenceHttp.new([ 400, { "errors" => [ { "code" => "insufficientCredits", "message" => "Insufficient credits." } ] } ])

    assert_raises(Ai::OutOfCredits) do
      Ai::ImageGenerator.new(provider: "runware", client: http, ffmpeg: FakeFfmpeg.new, wait: ->(_) { flunk "waited" })
                        .call(prompt: "x")
    end
    assert_equal 1, http.posts.size
  end

  test "a failed trim becomes Ai::Error" do
    ffmpeg = FakeFfmpeg.new(error: Media::Ffmpeg::Error.new("ffmpeg failed: bad image"))

    error = assert_raises(Ai::Error) { generator_with(FakeHttp.new(image_body), ffmpeg: ffmpeg).call(prompt: "x") }
    assert_equal "Image generation failed: ffmpeg failed: bad image", error.message
  end

  test "a reply with no image raises a clear error" do
    error = assert_raises(Ai::Error) { generator_with(FakeHttp.new({ "data" => [] })).call(prompt: "x") }
    assert_equal "Provider returned no image", error.message
  end

  test "a model can be named, as Studio models do" do
    http = FakeHttp.new(image_body)

    result = Ai::ImageGenerator.new(provider: "runware", model: "runware:400@2", client: http, ffmpeg: FakeFfmpeg.new)
                                  .call(prompt: "x")

    assert_equal "runware:400@2", http.tasks.sole[:model]
    assert_equal "runware:400@2", result.model
  end

  test "a Studio model uses its own sizes, and only FLUX.2 klein 4B is trimmed" do
    http = FakeHttp.new(image_body)
    sizes = { "thumbnail" => [ 1376, 768 ], "square" => [ 1024, 1024 ] }

    result = Ai::ImageGenerator.new(provider: "runware", model: "google:nano-banana@2.1", client: http, ffmpeg: FakeFfmpeg.new,
                                    sizes: sizes).call(prompt: "x", size: Ai::ImageGenerator::THUMBNAIL_SIZE)

    assert_equal [ 1376, 768 ], http.tasks.sole.values_at(:width, :height)
    assert_equal JPG, result.image, "no border cut off: it would cut into a thumbnail's title"
  end

  test "the six Image studio models are listed, each with a Runware or OpenAI model and a credit price" do
    models = CreationModels.for("image")

    assert_equal 6, models.size
    assert models.all? { |model| model.credits_per_image.to_i.positive? && model.tags.present? && model.speed }
    assert models.select { |model| model.provider == "runware" }.all? { |model| model.sizes.keys.sort == %w[landscape portrait square thumbnail] }
  end
end
