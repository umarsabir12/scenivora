require "test_helper"

class GenerateShotKeyframeJobTest < ActiveJob::TestCase
  # Fake image generator: records the call, returns a tiny JPEG stand-in or raises.
  class FakeImages
    attr_reader :calls

    def initialize(error: nil)
      @error = error
      @calls = []
    end

    def call(**options)
      raise @error if @error

      @calls << options
      Ai::ImageGenerator::Result.new(image: "JPEG", content_type: "image/jpeg", provider: "runware", model: "runware:400@4",
                                     cost_usd: BigDecimal("0.0011"))
    end
  end

  setup do
    @user = users(:one)
    @user.update!(credits_balance: 20)
    @film = Film.start!(@user)
    @film.update!(options: @film.options.merge("shape" => "portrait"))
    @shot = @film.shots.first
    @shot.update!(prompt: "A rider at dawn", options: @shot.options.merge("style" => "watercolor"))
  end

  def run_job(images)
    with_stubbed_new(Ai::ImageGenerator, images) { GenerateShotKeyframeJob.perform_now(@shot, 5) }
  end

  test "makes the description in the shot's look and the film's shape, and the shot starts from it" do
    images = FakeImages.new

    run_job(images)

    assert_equal [ { prompt: "A rider at dawn", style: "watercolor", size: "1024x1536", character: nil, real_person: true } ], images.calls
    @shot.reload
    assert @shot.starts_from_image?
    assert_nil @shot.keyframe_status
    assert_equal "JPEG", @shot.start_image.download
    assert_equal [ "film_keyframe", BigDecimal("0.0011") ], @user.api_usages.last.values_at(:operation, :cost_usd)
  end

  test "a shot with a character is drawn with the character's pictures, on the engine that takes them" do
    character = @user.characters.create!(name: "Old Captain", picture: { io: StringIO.new("\xFF\xD8jpeg".b), filename: "c.jpg", content_type: "image/jpeg" })
    @shot.update!(character: character)
    images = FakeImages.new
    engine = nil

    original = Ai::ImageGenerator.method(:new)
    Ai::ImageGenerator.define_singleton_method(:new) { |**options| engine = options; images }
    begin
      GenerateShotKeyframeJob.perform_now(@shot, 5)
    ensure
      Ai::ImageGenerator.define_singleton_method(:new, original)
    end

    assert_equal character, images.calls.sole[:character]
    assert_equal [ "runware", "bfl:flux@3.1-image" ], engine.values_at(:provider, :model)
    assert @shot.reload.starts_from_image?
  end

  test "a failure refunds the credits and says why" do
    run_job(FakeImages.new(error: Ai::Error.new("Runware is busy")))

    assert_equal [ "failed", "Runware is busy" ], @shot.reload.values_at(:keyframe_status, :keyframe_error)
    assert_equal 25, @user.reload.credits_balance
    assert_not @shot.start_image.attached?
  end
end
