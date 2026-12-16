require "test_helper"

class GenerateCreationJobTest < ActiveJob::TestCase
  # Fake speech provider: numbered MP3 stand-ins, or an error.
  class FakeSpeech
    attr_reader :calls

    def initialize(error: nil)
      @calls = []
      @error = error
    end

    def call(text:, voice:, speed:, **)
      raise @error if @error

      @calls << { text: text, voice: voice, speed: speed }
      Ai::SpeechGenerator::Result.new(audio: "MP3-PART-#{@calls.size}", provider: "deepinfra", model: "hexgrad/Kokoro-82M",
                                      characters: text.length, cost_usd: BigDecimal("0.001"))
    end
  end

  # Fake ffmpeg: joins the part bytes and reports a fixed duration.
  class FakeFfmpeg
    DURATION_MS = 42_000

    def concat(part_paths, output_path)
      File.binwrite(output_path, part_paths.map { |path| File.read(path) }.join)
    end

    def master_voice(input_path, output_path)
      File.binwrite(output_path, File.binread(input_path))
    end

    def pad_audio(input_path, output_path, **)
      FileUtils.cp(input_path, output_path)
      output_path
    end

    def encode_mp3(input_path, output_path, **)
      FileUtils.cp(input_path, output_path)
      output_path
    end

    def loudness(_path) = -25.0

    def duration_ms(_path) = DURATION_MS
  end

  setup do
    @user = users(:one)
    @user.update!(credits_balance: 5)
  end

  def speech_creation(prompt: "Tides follow the moon.")
    Creation.start!(@user, kind: "speech", model_key: "deepinfra-kokoro", prompt: prompt,
                           options: { "voice" => "emma", "speed" => "1.1" })
  end

  def run_job(creation, speech: FakeSpeech.new, ffmpeg: FakeFfmpeg.new)
    with_stubbed_new(Ai::SpeechGenerator, speech) do
      with_stubbed_new(Media::Ffmpeg, ffmpeg) { GenerateCreationJob.perform_now(creation) }
    end
  end

  test "voices long text in parts, joins them into one MP3 and records the cost" do
    text = Array.new(250) { |i| "Sentence #{i} carries the story on." }.join(" ")
    @user.update!(credits_balance: 20)
    creation = speech_creation(prompt: text)
    speech = FakeSpeech.new

    run_job(creation, speech: speech)

    creation.reload
    assert creation.ready?
    assert speech.calls.size > 1
    assert speech.calls.all? { |call| call[:voice] == "emma" && call[:speed] == 1.1 }
    assert_equal text.split, speech.calls.map { |call| call[:text] }.join(" ").split
    assert creation.file.attached?
    assert_equal FakeFfmpeg::DURATION_MS, creation.duration_ms
    usage = creation.api_usages.sole
    assert_equal [ "deepinfra", "create_speech", speech.calls.sum { |call| call[:text].length } ], [ usage.provider, usage.operation, usage.units ]
    assert_nil usage.project_id
  end

  test "a failure refunds the credits and shows the reason" do
    creation = speech_creation
    assert_equal 4, @user.reload.credits_balance

    run_job(creation, speech: FakeSpeech.new(error: Ai::Error.new("The voice provider is down.")))

    assert creation.reload.failed?
    assert_equal "The voice provider is down.", creation.error
    assert_equal 5, @user.reload.credits_balance
    assert_equal "create_speech_refund", @user.credit_transactions.last.reason
  end

  test "a creation that already ran is not run or refunded again" do
    creation = speech_creation
    creation.update!(status: "failed")

    run_job(creation, speech: FakeSpeech.new(error: Ai::Error.new("should not be called")))

    assert_equal 4, @user.reload.credits_balance
  end

  # Fake image provider: a PNG stand-in, or an error.
  class FakeImages
    attr_reader :calls

    def initialize(error: nil)
      @calls = []
      @error = error
    end

    def call(prompt:, style:, size:, character: nil, real_person: false)
      raise @error if @error

      @calls << { prompt: prompt, style: style, size: size, character: character, real_person: real_person }
      Ai::ImageGenerator::Result.new(image: "\x89PNG".b, content_type: "image/png", provider: "openai",
                                     model: "gpt-image-1-mini", cost_usd: BigDecimal("0.013"))
    end
  end

  def image_creation
    @user.update!(credits_balance: 20)
    Creation.start!(@user, kind: "image", model_key: "openai-gpt-image-1-mini", prompt: "A lighthouse at dawn",
                           options: { "style" => "illustration", "size" => "1024x1536" })
  end

  test "makes the image with the chosen style and size, and records its cost" do
    creation = image_creation
    images = FakeImages.new

    with_stubbed_new(Ai::ImageGenerator, images) { GenerateCreationJob.perform_now(creation) }

    assert creation.reload.ready?
    # Real people may be shown in the studios, so the image model isn't told everyone is made up.
    assert_equal [ { prompt: "A lighthouse at dawn", style: "illustration", size: "1024x1536", character: nil, real_person: true } ], images.calls
    assert_equal "image/png", creation.file.content_type
    usage = creation.api_usages.sole
    assert_equal [ "create_image", 1, BigDecimal("0.013") ], [ usage.operation, usage.units, usage.cost_usd ]
  end

  test "an image with a character sends the character along" do
    @user.update!(credits_balance: 20)
    character = @user.characters.create!(name: "Old Captain", picture: { io: StringIO.new("\xFF\xD8jpeg".b), filename: "c.jpg", content_type: "image/jpeg" })
    creation = Creation.start!(@user, kind: "image", model_key: "runware-flux-3-1", prompt: "At the wheel in a storm", character: character,
                                      options: { "style" => "photo", "size" => "1536x1024" })
    images = FakeImages.new

    with_stubbed_new(Ai::ImageGenerator, images) { GenerateCreationJob.perform_now(creation) }

    assert creation.reload.ready?
    assert_equal character, images.calls.sole[:character]
  end

  test "a failed image refunds its credits" do
    creation = image_creation
    assert_equal 10, @user.reload.credits_balance

    with_stubbed_new(Ai::ImageGenerator, FakeImages.new(error: Ai::Error.new("Rejected by the safety system."))) do
      GenerateCreationJob.perform_now(creation)
    end

    assert creation.reload.failed?
    assert_equal "Rejected by the safety system.", creation.error
    assert_equal 20, @user.reload.credits_balance
  end

  class FakeVideos
    attr_reader :calls

    def initialize(error: nil)
      @calls = []
      @error = error
    end

    def call(**options)
      raise @error if @error

      @calls << options
      Ai::VideoGenerator::Result.new(video: "mp4".b, content_type: "video/mp4", provider: "runware",
                                     model: "bfl:flux@3-video", cost_usd: BigDecimal("0.8571"))
    end
  end

  # Fake ffmpeg for clips: crops the starting picture to a marker, keeps the clip's bytes, and
  # remembers whether the sound was kept.
  class FakeClipFfmpeg
    DURATION_MS = 4_840
    attr_reader :crops, :sounds

    def initialize
      @crops = []
      @sounds = []
    end

    def cover_image(input_path, output_path, width:, height:)
      @crops << [ File.binread(input_path), width, height ]
      File.binwrite(output_path, "CROPPED-#{width}x#{height}")
      output_path
    end

    def finish_clip(input_path, output_path, sound:)
      @sounds << sound
      File.binwrite(output_path, File.binread(input_path))
      output_path
    end

    def duration_ms(_path) = DURATION_MS
  end

  def video_creation(image: nil, model_key: "runware-flux-3-video", shape: "landscape", resolution: "720p", sound: "0")
    @user.update!(credits_balance: 270)
    Creation.start!(@user, kind: "video", model_key: model_key, prompt: "Cavalry charging at dawn", input_image: image,
                           options: { "style" => "vintage", "shape" => shape, "duration" => "5", "resolution" => resolution, "sound" => sound })
  end

  def run_video_job(creation, videos: FakeVideos.new, ffmpeg: FakeClipFfmpeg.new)
    with_stubbed_new(Ai::VideoGenerator, videos) do
      with_stubbed_new(Media::Ffmpeg, ffmpeg) { GenerateCreationJob.perform_now(creation) }
    end
  end

  test "makes the clip with the chosen options, from the starting picture, and records its cost" do
    picture = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("\xFF\xD8jpeg".b), filename: "start.jpg", content_type: "image/jpeg")
    creation = video_creation(image: picture)
    assert_equal 170, creation.credits_charged
    videos = FakeVideos.new
    ffmpeg = FakeClipFfmpeg.new

    run_video_job(creation, videos: videos, ffmpeg: ffmpeg)

    assert creation.reload.ready?
    call = videos.calls.sole
    assert_equal [ "Cavalry charging at dawn", "vintage", "landscape", 5, "720p", false ],
                 call.values_at(:prompt, :style, :shape, :duration, :resolution, :sound)
    assert_equal [ [ "\xFF\xD8jpeg".b, 1280, 704 ] ], ffmpeg.crops, "the picture is cut to FLUX's 720p landscape size"
    assert_equal [ "CROPPED-1280x704", "image/jpeg" ], call.values_at(:image, :image_type)
    assert call[:real_person]
    assert_equal [ false ], ffmpeg.sounds
    assert_equal "video/mp4", creation.file.content_type
    assert_equal "mp4", creation.file.download
    assert_equal FakeClipFfmpeg::DURATION_MS, creation.duration_ms, "the clip's measured length, not the length asked for"
    usage = creation.api_usages.sole
    assert_equal [ "create_video", 5, BigDecimal("0.8571") ], [ usage.operation, usage.units, usage.cost_usd ]
  end

  test "a portrait clip's starting picture is cut to portrait, so the clip comes out portrait" do
    picture = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("png".b), filename: "start.png", content_type: "image/png")
    creation = video_creation(image: picture, model_key: "runware-minimax-h3-lite", shape: "portrait", resolution: "768p")
    videos = FakeVideos.new
    ffmpeg = FakeClipFfmpeg.new

    run_video_job(creation, videos: videos, ffmpeg: ffmpeg)

    assert creation.reload.ready?
    assert_equal [ [ "png".b, 768, 1344 ] ], ffmpeg.crops
    assert_equal "CROPPED-768x1344", videos.calls.sole[:image]
  end

  test "sound is kept only when it's on and the engine has a sound switch" do
    { [ "runware-flux-3-video", "720p", "1" ] => true, [ "runware-flux-3-video", "720p", "0" ] => false,
      [ "runware-minimax-h3-lite", "480p", "1" ] => false }.each do |(model_key, resolution, sound), kept|
      ffmpeg = FakeClipFfmpeg.new
      run_video_job(video_creation(model_key: model_key, resolution: resolution, sound: sound), ffmpeg: ffmpeg)

      assert_equal [ kept ], ffmpeg.sounds, "#{model_key} with sound #{sound}"
    end
  end

  test "a failed clip refunds its credits" do
    creation = video_creation
    assert_equal 100, @user.reload.credits_balance, "270 less 170 for 5 s at 720p"

    with_stubbed_new(Ai::VideoGenerator, FakeVideos.new(error: Ai::Error.new("Video generation failed: Content flagged."))) do
      GenerateCreationJob.perform_now(creation)
    end

    assert creation.reload.failed?
    assert_equal 270, @user.reload.credits_balance
  end
end
