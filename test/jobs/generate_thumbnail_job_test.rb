require "test_helper"

class GenerateThumbnailJobTest < ActiveJob::TestCase
  class FakeImages
    attr_reader :options

    def initialize(error: nil)
      @error = error
    end

    def call(**options)
      raise @error if @error

      @options = options
      Ai::ImageGenerator::Result.new(image: File.binread(Rails.root.join("test/fixtures/files/scene.png")), content_type: "image/png", provider: "runware",
                                     model: "runware:400@4", cost_usd: BigDecimal("0.0011"))
    end
  end

  setup do
    @user = users(:one)
    @user.update!(credits_balance: 0)
    @project = @user.projects.create!(prompt: "The Panama Canal opens", tone: "documentary", target_length_minutes: 3)
    @project.update!(ai_look: "cinematic")
    @project.scenes.create!(position: 1, text: "In 1914 the first ship crossed.", start_ms: 0, duration_ms: 9_000,
                            plan: { "visual_intent" => "A steamship in the Culebra Cut" })
  end

  test "makes a 16:9 thumbnail in the video's look, without text, and records its cost" do
    images = FakeImages.new

    with_stubbed_new(Ai::ImageGenerator, images) { GenerateThumbnailJob.perform_now(@project, 5) }

    assert_match "The Panama Canal opens", images.options[:prompt]
    assert_match "A steamship in the Culebra Cut", images.options[:prompt]
    assert_equal [ "cinematic", false ], images.options.values_at(:style, :real_person)
    @project.reload
    assert @project.ai_thumbnail_image.attached?
    assert_equal [ 1280, 720 ], Media::Ffmpeg.new.dimensions(ActiveStorage::Blob.service.path_for(@project.ai_thumbnail_image.key))
    assert_equal "done", @project.settings.dig("thumbnail", "status")
    assert @project.api_usages.exists?(operation: "ai_thumbnail")
  end

  test "a video about a real person keeps its look for the thumbnail; an Islamic topic keeps its depiction" do
    @project.scenes.first.update!(plan: { "ai_fallback_allowed" => false })
    images = FakeImages.new

    with_stubbed_new(Ai::ImageGenerator, images) { GenerateThumbnailJob.perform_now(@project, 5) }
    assert_equal [ @project.ai_look, true ], images.options.values_at(:style, :real_person)

    @project.scenes.first.update!(plan: { "depiction" => "no_face" })
    with_stubbed_new(Ai::ImageGenerator, images) { GenerateThumbnailJob.perform_now(@project, 5) }
    assert_equal "no_face", images.options[:style]
  end

  test "a failed thumbnail refunds its credits" do
    with_stubbed_new(Ai::ImageGenerator, FakeImages.new(error: Ai::Error.new("busy"))) { GenerateThumbnailJob.perform_now(@project, 5) }

    assert_equal 5, @user.reload.credits_balance
    assert_not @project.reload.ai_thumbnail_image.attached?
    assert_equal "failed", @project.settings.dig("thumbnail", "status")
  end
end
