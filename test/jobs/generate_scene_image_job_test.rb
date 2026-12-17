require "test_helper"

class GenerateSceneImageJobTest < ActiveJob::TestCase
  class FakeGenerator
    def initialize(error: nil)
      @error = error
    end

    attr_reader :style, :real_person, :custom_style, :size, :prompts, :references

    def call(prompt:, style:, real_person:, custom_style: nil, size: Ai::ImageGenerator::SIZE, references: [])
      (@prompts ||= []) << prompt
      (@references ||= []) << references
      @size = size
      @style = style
      @custom_style = custom_style
      @real_person = real_person
      raise @error if @error

      Ai::ImageGenerator::Result.new(image: "\x89PNG fake".b, content_type: "image/png", provider: "openai",
                                     model: "gpt-image-1-mini", cost_usd: BigDecimal("0.0082"))
    end
  end

  setup do
    @user = users(:one)
    @project = @user.projects.create!(prompt: "A boxer's comeback", tone: "dramatic", target_length_minutes: 3)
    @scene = @project.scenes.create!(position: 1, text: "A small gym with a broken heater.", start_ms: 0,
                                     duration_ms: 10_000, ai_status: "generating")
    @old = @scene.images.create!(provider: "wikimedia_commons", image_url: "https://img.example/a.jpg",
                                 credit: "Jane", license: "CC0", selected: true)
    @user.grant_credits!(5, reason: "manual_grant")
    @user.charge_credits!(5, reason: "ai_image", project: @project)
  end

  # Answers the AI picture check with the problems given, in order ("" passes), the last repeating.
  class FakeCheck
    attr_reader :calls

    def initialize(*problems)
      @problems = problems.presence || [ "" ]
      @calls = []
    end

    def call(jpeg:, narration:, period: nil, look: nil, shot: nil, people: nil, fiction: false)
      @calls << { jpeg: jpeg, narration: narration, period: period, people: people, fiction: fiction }
      problem = @problems[[ @calls.size - 1, @problems.size - 1 ].min]
      Ai::AiPictureCheck::Result.new(ok: problem.empty?, problem: problem, total_tokens: 300, cost_usd: BigDecimal("0.0005"))
    end
  end

  # Makes the check's preview without running ffmpeg on the fake image bytes.
  class FakeFfmpeg
    def jpeg_preview(_input, output, width: 512)
      File.binwrite(output, "jpeg")
      output
    end
  end

  def run_job(generator, check: FakeCheck.new, prompt: "Old gym with a broken heater", engine: "auto")
    with_stubbed_new(Ai::ImageGenerator, generator) do
      with_stubbed_new(Ai::AiPictureCheck, check) do
        with_stubbed_new(Media::Ffmpeg, FakeFfmpeg.new) do
          GenerateSceneImageJob.perform_now(@scene, prompt, 5, nil, engine)
        end
      end
    end
  end

  # A generator that picks another picture for the scene while the AI one is being made, as a user would.
  class PickingGenerator < FakeGenerator
    def initialize(scene, picked)
      super()
      @scene = scene
      @picked = picked
    end

    def call(**args)
      @picked.select!
      super
    end
  end

  test "a picture the user picks while the AI image is made stays picked; the AI one waits in the swap panel" do
    mine = @scene.images.create!(provider: "wikimedia_commons", credit: "Bo", license: "CC0", image_url: "https://img.example/mine.jpg")

    run_job(PickingGenerator.new(@scene, mine))

    @scene.reload
    assert_equal mine, @scene.selected_image
    ai = @scene.images.find_by!(provider: "ai")
    assert_not ai.selected?
    assert_equal "Your AI image is ready in the swap panel.", @scene.media_note
    assert_nil @scene.ai_status
  end

  test "with the same picture still selected, or none, the AI image is selected" do
    run_job(FakeGenerator.new)
    assert @scene.reload.selected_image.ai?

    @scene.images.update_all(selected: false)
    @scene.update!(ai_status: "generating")
    run_job(FakeGenerator.new)
    assert @scene.reload.selected_image.ai?
  end

  test "a picture that names one of the cast is checked against how they look, and made as a real person" do
    @project.merge_settings!({ "cast" => [ { "name" => "Joe Frazier", "also_called" => [ "Frazier" ],
                                             "looks" => "a Black American man in his late 20s, short hair, stocky build" } ] })
    @scene.update!(plan: { "fiction" => true })
    check = FakeCheck.new
    generator = FakeGenerator.new
    run_job(generator, check: check, prompt: "Frazier hits the heavy bag")

    assert_equal "Frazier (Joe Frazier): a Black American man in his late 20s, short hair, stocky build.", check.calls.first[:people]
    assert_equal true, check.calls.first[:fiction]
    assert_equal true, generator.real_person
  end

  test "a scene naming a cast member is made on FLUX 3.1 with their picture, made once and kept (project 66)" do
    @project.merge_settings!({ "cast" => [ { "name" => "Thanh", "also_called" => [], "looks" => "a 30-year-old Vietnamese woman" } ] })
    generator = FakeGenerator.new
    models = []
    original = Ai::ImageGenerator.method(:new)
    Ai::ImageGenerator.define_singleton_method(:new) { |**options| models << options[:model]; generator }
    begin
      with_stubbed_new(Ai::AiPictureCheck, FakeCheck.new) do
        with_stubbed_new(Media::Ffmpeg, FakeFfmpeg.new) do
          GenerateSceneImageJob.perform_now(@scene, "Thanh walks after dinner", 5)
          @scene.update!(ai_status: "generating")
          GenerateSceneImageJob.perform_now(@scene, "Thanh at the table", 5)
        end
      end
    ensure
      Ai::ImageGenerator.define_singleton_method(:new, original)
    end

    portrait, *scenes = generator.prompts
    assert_includes portrait, "Tight close-up of the face of Thanh (a 30-year-old Vietnamese woman)"
    assert_equal [ "Thanh walks after dinner", "Thanh at the table" ], scenes
    picture = "data:image/png;base64,#{Base64.strict_encode64("\x89PNG fake".b)}"
    assert_equal [ [], [ picture ], [ picture ] ], generator.references
    assert_equal [ CastPictures.model.model ] * 3, models
    assert_equal [ "cast-v2-thanh-#{@project.ai_look}.jpg" ], @project.reload.cast_pictures.map { |picture| picture.filename.to_s }
    assert_equal 1, @project.api_usages.where(operation: "cast_picture").count
  end

  test "a scene with no cast, or made Fast, goes to the look's usual generator with no pictures" do
    @project.merge_settings!({ "cast" => [ { "name" => "Thanh", "also_called" => [], "looks" => "a 30-year-old Vietnamese woman" } ] })
    generator = FakeGenerator.new
    run_job(generator)
    @scene.update!(ai_status: "generating")
    run_job(generator, prompt: "Thanh at the table", engine: "fast")

    assert_equal [ [], [] ], generator.references
    assert_not @project.reload.cast_pictures.attached?
  end

  test "each AI picture is checked, and the check's cost recorded" do
    @project.merge_settings!({ "period_look" => "Philadelphia, 1975." })
    check = FakeCheck.new
    run_job(FakeGenerator.new, check: check)

    assert_equal "ai", @scene.reload.media_check
    assert_equal [ { jpeg: "jpeg", narration: "A small gym with a broken heater.", period: "Philadelphia, 1975.",
                     people: "", fiction: false } ], check.calls
    assert_equal BigDecimal("0.0005"), @project.api_usages.find_by!(operation: "ai_image_check").cost_usd
  end

  test "a picture that fails the check is made once more, told what to avoid" do
    generator = FakeGenerator.new
    run_job(generator, check: FakeCheck.new("a modern assault rifle", ""))

    assert_equal [ "Old gym with a broken heater", "Old gym with a broken heater Avoid: a modern assault rifle." ], generator.prompts
    assert_equal "ai", @scene.reload.media_check
    assert_equal 1, @scene.images.where(provider: "ai").count
    assert_equal 2, @project.api_usages.where(operation: "ai_image").count
  end

  test "a picture that fails twice is kept, flagged for the user, and not refunded" do
    run_job(FakeGenerator.new, check: FakeCheck.new("writing on the wall"))

    @scene.reload
    assert_equal "ai_flagged", @scene.media_check
    assert_match "writing on the wall", @scene.media_note
    assert @scene.selected_image.ai?
    assert_equal 0, @user.reload.credits_balance
  end

  test "stores the AI image, selects it, and records its cost" do
    run_job(FakeGenerator.new)

    image = @scene.images.find_by(provider: "ai")
    assert image.file.attached?
    assert image.selected?
    assert_equal "Old gym with a broken heater", image.prompt
    assert_not @old.reload.selected?
    assert_nil @scene.reload.ai_status
    assert_equal BigDecimal("0.0082"), @project.api_usages.find_by(operation: "ai_image").cost_usd
    assert_equal true, @project.reload.settings["ai_images"]
    assert_equal 0, @user.reload.credits_balance
  end

  test "a failure refunds the credits and records the error" do
    run_job(FakeGenerator.new(error: Ai::Error.new("Image generation failed: rejected by safety system")))

    assert_equal 5, @user.reload.credits_balance
    assert_equal "ai_image_refund", @user.credit_transactions.order(:id).last.reason
    assert_equal "failed", @scene.reload.ai_status
    assert_equal "Image generation failed: rejected by safety system", @scene.ai_error
    assert @old.reload.selected?
    assert_nil @project.api_usages.find_by(operation: "ai_image")
  end

  test "a real-person scene keeps the video's look and isn't told the people are made up" do
    @scene.update!(plan: { "ai_fallback_allowed" => false })
    generator = FakeGenerator.new

    run_job(generator)

    assert_equal "photo", generator.style
    assert generator.real_person
  end

  test "a Short's AI image is made in portrait" do
    generator = FakeGenerator.new
    with_stubbed_new(Ai::ImageGenerator, generator) { GenerateSceneImageJob.perform_now(@scene, "A gym.", 5) }
    assert_equal Ai::ImageGenerator::SIZE, generator.size

    @project.update!(target_length_minutes: "short")
    with_stubbed_new(Ai::ImageGenerator, generator) { GenerateSceneImageJob.perform_now(@scene.reload, "A gym.", 5) }
    assert_equal "1024x1536", generator.size
  end

  test "a project that has spent its cost cap makes no image and gives the credits back" do
    @project.api_usages.create!(provider: "openai", operation: "research", units: 1, cost_usd: Project::COST_CAP_USD)
    generator = FakeGenerator.new

    run_job(generator)

    assert_nil generator.prompts
    assert_equal "failed", @scene.reload.ai_status
    assert_match "of its $0.50 limit", @scene.ai_error
    assert_equal 5, @user.reload.credits_balance
  end
end
