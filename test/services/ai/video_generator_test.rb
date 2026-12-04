require "test_helper"

class Ai::VideoGeneratorTest < ActiveSupport::TestCase
  # Answers each post with the next body, repeating the last one, and keeps what was sent.
  class SequenceHttp
    attr_reader :posts

    def initialize(*bodies)
      @bodies = bodies
      @posts = []
    end

    def post(tasks)
      @posts << tasks
      [ 200, @bodies.size > 1 ? @bodies.shift : @bodies.first ]
    end
  end

  ACCEPTED = { "data" => [ { "taskType" => "videoInference" } ] }.freeze

  def finished(task_uuid)
    { "data" => [ { "taskUUID" => task_uuid, "status" => "success", "videoURL" => "https://vm.runware.ai/clip.mp4", "cost" => 0.8571 } ] }
  end

  # A client whose replies to polls name the task it was sent.
  def http_finishing_after(processing_polls)
    http = SequenceHttp.new(ACCEPTED)
    def http.post(tasks)
      @posts << tasks
      return [ 200, @bodies.first ] if @posts.size == 1

      uuid = @posts.first.first[:taskUUID]
      done = @posts.size > @processing + 1
      [ 200, { "data" => [ done ? { "taskUUID" => uuid, "status" => "success", "videoURL" => "https://vm.runware.ai/clip.mp4", "cost" => 0.8571 }
                                : { "taskUUID" => uuid, "status" => "processing" } ] } ]
    end
    http.instance_variable_set(:@processing, processing_polls)
    http
  end

  def generator(http, waits: [], key: "runware-flux-3-video")
    Ai::VideoGenerator.new(spec: CreationModels.find("video", key), client: http, wait: ->(seconds) { waits << seconds },
                           download: ->(url) { "mp4 from #{url}" })
  end

  def call(generator, **options)
    generator.call(prompt: "Ottoman cavalry charging across a plain", style: "cinematic", shape: "landscape",
                   duration: 5, resolution: "720p", **options)
  end

  test "sends one FLUX 3 Video task, polls until it's done, and returns the clip with Runware's cost" do
    http = http_finishing_after(2)
    waits = []

    result = call(generator(http, waits: waits))

    task = http.posts.first.sole
    assert_equal [ "videoInference", "bfl:flux@3-video", 5, 1280, 704 ], task.values_at(:taskType, :model, :duration, :width, :height)
    assert_equal({ audio: true, safetyTolerance: 2 }, task[:settings])
    assert_equal "async", task[:deliveryMethod]
    assert task[:includeCost]
    assert_includes task[:positivePrompt], "Cinematic film footage"
    assert_includes task[:positivePrompt], "looks like no real or famous individual"
    assert_includes task[:positivePrompt], "No text, captions"
    assert_nil task[:inputs]

    assert_equal [ "getResponse" ], http.posts.drop(1).map { |posts| posts.sole[:taskType] }.uniq
    assert_equal 3, waits.size
    assert_equal "mp4 from https://vm.runware.ai/clip.mp4", result.video
    assert_equal BigDecimal("0.8571"), result.cost_usd
    assert_equal [ "runware", "bfl:flux@3-video", "video/mp4" ], [ result.provider, result.model, result.content_type ]
  end

  test "a clip turned away while money is held for running requests is sent again (project 51)" do
    http = SequenceHttp.new
    def http.post(tasks)
      @posts << tasks
      if @posts.size == 1
        return [ 400, { "errors" => [ { "message" => "Insufficient available balance. 3.3327 credits are currently reserved " \
                                                       "for requests in progress, and this request needs 2 credits." } ] } ]
      end
      return [ 200, { "data" => [ { "taskType" => "videoInference" } ] } ] if @posts.size == 2

      uuid = @posts.second.first[:taskUUID]
      [ 200, { "data" => [ { "taskUUID" => uuid, "status" => "success", "videoURL" => "https://vm.runware.ai/clip.mp4", "cost" => 0.06 } ] } ]
    end

    result = call(generator(http))

    assert_equal 2, http.posts.count { |tasks| tasks.first[:taskType] == "videoInference" }
    assert_not_equal http.posts.first.first[:taskUUID], http.posts.second.first[:taskUUID]
    assert_equal BigDecimal("0.06"), result.cost_usd
  end

  test "a starting picture is sent as the first frame, and sound can be switched off" do
    http = http_finishing_after(0)

    call(generator(http), sound: false, image: "\xFF\xD8jpeg".b, image_type: "image/jpeg", shape: "portrait", resolution: "1080p")

    task = http.posts.first.sole
    assert_equal [ "data:image/jpeg;base64,#{Base64.strict_encode64("\xFF\xD8jpeg".b)}" ], task[:inputs][:frameImages]
    assert_equal false, task[:settings][:audio]
    assert_equal [ 1088, 1920 ], [ task[:width], task[:height] ]
  end

  test "an empty Runware account stops as out of credits" do
    http = SequenceHttp.new({ "errors" => [ { "code" => "insufficientCredits", "message" => "Insufficient credits." } ] })

    assert_raises(Ai::OutOfCredits) { call(generator(http)) }
  end

  test "a task Runware gives up on fails with its reason" do
    http = SequenceHttp.new(ACCEPTED)
    def http.post(tasks)
      @posts << tasks
      return [ 200, @bodies.first ] if @posts.size == 1

      [ 200, { "data" => [ { "taskUUID" => @posts.first.first[:taskUUID], "status" => "error", "message" => "Content flagged." } ] } ]
    end

    error = assert_raises(Ai::Error) { call(generator(http)) }
    assert_equal "Video generation failed: Content flagged.", error.message
  end

  test "a clip that never finishes stops after the time limit" do
    http = http_finishing_after(10_000)

    error = assert_raises(Ai::Error) { call(generator(http)) }
    assert_match "took longer than 15 minutes", error.message
  end

  test "unknown options are refused before anything is sent" do
    http = SequenceHttp.new(ACCEPTED)

    assert_raises(ArgumentError) { call(generator(http), duration: 7) }
    assert_raises(ArgumentError) { call(generator(http), resolution: "4k") }
    assert_empty http.posts
  end

  test "Wan 3.0 gets its own sizes and settings: sound switch, and no prompt rewriting of its own" do
    http = http_finishing_after(0)

    call(generator(http, key: "runware-wan-3"), duration: 30, resolution: "720p", sound: false)

    task = http.posts.first.sole
    assert_equal [ "alibaba:wan@3.0", 30, 1280, 720 ], task.values_at(:model, :duration, :width, :height)
    assert_equal({ promptExtend: false, audio: false }, task[:settings])
  end

  test "LTX-2.3 Fast takes sizes in multiples of 64 and has no sound switch" do
    http = http_finishing_after(0)

    call(generator(http, key: "runware-ltx-2-3-fast"), resolution: "576p", shape: "portrait")

    task = http.posts.first.sole
    assert_equal [ "lightricks:ltx@2.3-fast", 576, 1024 ], task.values_at(:model, :width, :height)
    assert_equal({ enhancePrompt: false }, task[:settings])
  end

  test "MiniMax H3 Lite sends no settings, and with a starting picture sends the quality instead of a size" do
    http = http_finishing_after(0)
    call(generator(http, key: "runware-minimax-h3-lite"), resolution: "768p")
    task = http.posts.first.sole
    assert_equal [ "minimax:h3@lite", 1344, 768 ], task.values_at(:model, :width, :height)
    assert_nil task[:settings]
    assert_nil task[:resolution]

    http = http_finishing_after(0)
    call(generator(http, key: "runware-minimax-h3-lite"), resolution: "480p", image: "\xFF\xD8".b)
    task = http.posts.first.sole
    assert_equal "480p", task[:resolution]
    assert_nil task[:width]
  end

  test "Veo 3.1 switches sound in Google's settings, needs a size without a picture and the quality with one" do
    http = http_finishing_after(0)
    call(generator(http, key: "runware-veo-3-1-fast"), duration: 6, resolution: "1080p", sound: false)
    task = http.posts.first.sole
    assert_equal [ "google:3@3", 1920, 1080, 6 ], task.values_at(:model, :width, :height, :duration)
    assert_equal({ google: { generateAudio: false } }, task[:providerSettings])
    assert_nil task[:settings], "Veo has no settings.audio"
    assert_nil task[:resolution]

    http = http_finishing_after(0)
    call(generator(http, key: "runware-veo-3-1"), duration: 8, resolution: "720p", image: "\xFF\xD8".b)
    task = http.posts.first.sole
    assert_equal "720p", task[:resolution]
    assert_nil task[:width]
    assert_equal({ google: { generateAudio: true } }, task[:providerSettings])
  end

  test "Kling switches sound in its own settings, and with a picture sends no size at all" do
    http = http_finishing_after(0)
    call(generator(http, key: "runware-kling-3-pro"), duration: 15, resolution: "1080p", shape: "square")
    task = http.posts.first.sole
    assert_equal [ "klingai:kling-video@3-pro", 1440, 1440, 15 ], task.values_at(:model, :width, :height, :duration)
    assert_equal({ klingai: { sound: true } }, task[:providerSettings])

    http = http_finishing_after(0)
    call(generator(http, key: "runware-kling-2-6-pro"), duration: 10, resolution: "1080p", image: "\xFF\xD8".b, sound: false)
    task = http.posts.first.sole
    assert_nil task[:width]
    assert_nil task[:resolution]
    assert_equal({ klingai: { sound: false } }, task[:providerSettings])
  end

  test "Veo refuses a square clip and a 5-second one, which it doesn't make" do
    assert_raises(ArgumentError) { call(generator(http_finishing_after(0), key: "runware-veo-3-1-fast"), duration: 4, shape: "square") }
    assert_raises(ArgumentError) { call(generator(http_finishing_after(0), key: "runware-veo-3-1-fast"), duration: 5) }
  end

  test "a length or quality the engine doesn't offer is refused before anything is sent" do
    http = SequenceHttp.new(ACCEPTED)

    assert_raises(ArgumentError) { call(generator(http, key: "runware-minimax-h3-lite"), duration: 20, resolution: "480p") }
    assert_raises(ArgumentError) { call(generator(http, key: "runware-ltx-2-3-fast"), resolution: "720p") }
    assert_empty http.posts
  end
end
