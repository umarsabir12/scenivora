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

    assert_equal [ { prompt: "A rider at dawn", style: "watercolor", size: "1024x1536" } ], images.calls
    @shot.reload
    assert @shot.starts_from_image?
    assert_nil @shot.keyframe_status
    assert_equal "JPEG", @shot.start_image.download
    assert_equal [ "film_keyframe", BigDecimal("0.0011") ], @user.api_usages.last.values_at(:operation, :cost_usd)
  end

  test "a failure refunds the credits and says why" do
    run_job(FakeImages.new(error: Ai::Error.new("Runware is busy")))

    assert_equal [ "failed", "Runware is busy" ], @shot.reload.values_at(:keyframe_status, :keyframe_error)
    assert_equal 25, @user.reload.credits_balance
    assert_not @shot.start_image.attached?
  end
end
