require "test_helper"

class GenerateHookJobTest < ActiveJob::TestCase
  class FakeEnhancer
    attr_reader :prompt

    def call(prompt:, duration:, shape:)
      @prompt = prompt
      Ai::PromptEnhancer::Result.new(prompt: "Riders gallop across the plain as the camera tracks.", provider: "openai",
                                     model: "gpt-4o-mini", cost_usd: BigDecimal("0.0001"))
    end
  end

  class FakeVideos
    attr_reader :options

    def initialize(error: nil)
      @error = error
    end

    def call(**options)
      raise @error if @error

      @options = options
      Ai::VideoGenerator::Result.new(video: "mp4".b, content_type: "video/mp4", provider: "runware", model: "lightricks:ltx@2.3-fast",
                                     cost_usd: BigDecimal("0.30"))
    end
  end

  setup do
    @user = users(:one)
    @user.update!(credits_balance: 0)
    @project = @user.projects.create!(prompt: "Ottoman cavalry at Mohacs", tone: "documentary", target_length_minutes: 3)
    @scene = @project.scenes.create!(position: 1, text: "In 1526 the cavalry charged.", start_ms: 0, duration_ms: 9_000,
                                     plan: { "visual_intent" => "Cavalry charging across a plain" })
    @picture = @scene.images.create!(provider: "wikimedia_commons", image_url: "https://upload.wikimedia.org/a.jpg", credit: "x",
                                     license: "Public domain", selected: true)
  end

  # Answers the AI picture check: "" passes, anything else is what's wrong.
  class FakeCheck
    attr_reader :calls

    def initialize(problem = "")
      @problem = problem
      @calls = 0
    end

    def call(jpeg:, narration:, period: nil, look: nil, shot: nil, people: nil, fiction: false)
      @calls += 1
      Ai::AiPictureCheck::Result.new(ok: @problem.empty?, problem: @problem, total_tokens: 300, cost_usd: BigDecimal("0.0014"))
    end
  end

  # Takes the check's frame without running ffmpeg on the fake clip.
  class FakeFfmpeg
    attr_reader :seconds

    def frame_at(_video, output, seconds:, width: 512)
      @seconds = seconds
      File.binwrite(output, "jpeg")
      output
    end
  end

  def run_job(videos: FakeVideos.new, enhancer: FakeEnhancer.new, check: FakeCheck.new, ffmpeg: FakeFfmpeg.new)
    with_stubbed_new(Ai::PromptEnhancer, enhancer) do
      with_stubbed_new(Ai::VideoGenerator, videos) do
        with_stubbed_new(Ai::AiPictureCheck, check) do
          with_stubbed_new(Media::Ffmpeg, ffmpeg) do
            GenerateHookJob.perform_now(@project, "runware-ltx-2-3-fast", 10, "576p", 60)
          end
        end
      end
    end
  end

  test "makes a cinematic clip from the scene's plan, checks a frame from its middle, puts it in as scene 1 and records its cost" do
    videos = FakeVideos.new
    enhancer = FakeEnhancer.new
    check = FakeCheck.new
    ffmpeg = FakeFfmpeg.new

    run_job(videos: videos, enhancer: enhancer, check: check, ffmpeg: ffmpeg)

    assert_equal 1, check.calls
    assert_equal 5.0, ffmpeg.seconds
    assert_match "Cavalry charging across a plain", enhancer.prompt
    assert_equal [ "cinematic", "landscape", 10, "576p", false, false ],
                 videos.options.values_at(:style, :shape, :duration, :resolution, :sound, :real_person)
    assert_nil videos.options[:image], "never animates the archive picture"
    clip = @scene.reload.selected_image
    assert [ clip.ai?, clip.video?, clip.file.attached? ].all?
    assert_equal "https://upload.wikimedia.org/a.jpg", clip.poster_url
    assert_equal "jpeg", clip.poster.download, "shows a frame of its own"
    assert_equal "done", @project.reload.settings.dig("hook", "status")
    assert_equal [ "ai_hook", BigDecimal("0.30") ], @project.api_usages.find_by(operation: "ai_hook").values_at(:operation, :cost_usd)
  end

  test "a scene about a real person gets a painted clip, so it can't pass as real footage of them" do
    @scene.update!(plan: @scene.plan.merge("ai_fallback_allowed" => false))
    videos = FakeVideos.new

    run_job(videos: videos)

    assert videos.options[:real_person]
    assert_equal Project::HOOK_LOOK, videos.options[:style]
  end

  test "a drawn video's clip is in its own look" do
    @project.update!(ai_look: "stickman")
    videos = FakeVideos.new

    run_job(videos: videos)

    assert_equal "stickman", videos.options[:style]
  end

  test "a video in the user's own style gets its clip in that style" do
    @project.update!(custom_look: "Flat line art on slate black", ai_look: "custom")
    videos = FakeVideos.new

    run_job(videos: videos)

    assert_equal [ "custom", "Flat line art on slate black" ], videos.options.values_at(:style, :custom_style)
  end

  test "a clip that fails the picture check isn't used: its credits come back, scene 1 keeps its picture, the clip waits in the panel" do
    run_job(check: FakeCheck.new("a modern suburb at sunset"))

    assert_equal 60, @user.reload.credits_balance
    assert_equal @picture, @scene.reload.selected_image
    assert @scene.images.any?(&:video?), "the clip is kept, unpicked"
    assert_equal "failed", @project.reload.settings.dig("hook", "status")
    assert_match "a modern suburb at sunset", @project.settings.dig("hook", "error")
  end

  # A video generator that has the user pick another picture for scene 1 while the clip is made.
  class PickingVideos < FakeVideos
    def initialize(picked)
      super()
      @picked = picked
    end

    def call(**options)
      @picked.select!
      super
    end
  end

  test "a picture the user picks while the clip is made stays picked; the clip waits in the swap panel" do
    mine = @scene.images.create!(provider: "wikimedia_commons", credit: "Bo", license: "CC0", image_url: "https://img.example/mine.jpg")

    run_job(videos: PickingVideos.new(mine))

    @scene.reload
    assert_equal mine, @scene.selected_image
    assert @scene.images.find_by!(provider: "ai", media_type: "video").present?
    assert_equal "Your AI image is ready in the swap panel.", @scene.media_note
    assert_equal "done", @project.reload.settings.dig("hook", "status")
  end

  test "a failed clip on a scene 1 with no picture starts its AI image" do
    @user.update!(credits_balance: 0)
    @picture.update!(selected: false)
    @scene.update!(media_check: "ai_suggested")

    assert_enqueued_jobs 1, only: GenerateSceneImageJob do
      run_job(videos: FakeVideos.new(error: Ai::Error.new("Video generation failed: busy")))
    end
    assert @scene.reload.ai_generating?
    assert_equal 60 - CreditPricing.ai_image, @user.reload.credits_balance
  end

  test "a failed clip on a scene 1 showing only its waiting filler starts its AI image" do
    @picture.update!(selected: false)
    filler = Media::Fillers.clips.first
    @scene.images.create!(provider: "wikimedia_commons", media_type: "video", image_url: filler.video_url, credit: "x",
                          license: "CC0", selected: true)
    @scene.update!(media_check: "ai_suggested")

    assert_enqueued_jobs 1, only: GenerateSceneImageJob do
      run_job(videos: FakeVideos.new(error: Ai::Error.new("Video generation failed: busy")))
    end
  end

  test "a failed clip keeps a real picture on scene 1 and starts no AI image" do
    @scene.update!(media_check: "ai_suggested")

    assert_no_enqueued_jobs(only: GenerateSceneImageJob) do
      run_job(videos: FakeVideos.new(error: Ai::Error.new("Video generation failed: busy")))
    end
    assert_equal @picture, @scene.reload.selected_image
  end

  test "a failed clip with too few credits for scene 1's AI image leaves a note" do
    @user.update!(credits_balance: 0)
    @picture.update!(selected: false)
    @scene.update!(media_check: "ai_suggested")

    # The clip's 60 credits come back, but an AI image costs more here.
    with_stubbed_method(CreditPricing, :ai_image, -> { 61 }) do
      assert_no_enqueued_jobs(only: GenerateSceneImageJob) do
        run_job(videos: FakeVideos.new(error: Ai::Error.new("Video generation failed: busy")))
      end
    end
    assert_equal "Scene 1 still needs a picture: not enough credits for its AI image.", @scene.reload.media_note
  end

  test "a failed clip refunds its credits and keeps the picture" do
    run_job(videos: FakeVideos.new(error: Ai::Error.new("Video generation failed: busy")))

    assert_equal 60, @user.reload.credits_balance
    assert_equal @picture, @scene.reload.selected_image
    assert_equal [ "failed", "Video generation failed: busy" ], @project.reload.settings["hook"].values_at("status", "error")
  end
end
