require "test_helper"

class Ai::DeepInfraVideoTest < ActiveSupport::TestCase
  # Answers every post with one reply and keeps what was sent.
  class FakeHttp
    attr_reader :posts

    def initialize(status, body)
      @status = status
      @body = body
      @posts = []
    end

    def post(model, body)
      @posts << [ model, body ]
      [ @status, @body ]
    end
  end

  def fastwan
    CreationModels.find_video("deepinfra-fastwan-2-2")
  end

  def generator(http, downloads: [])
    download = ->(url) { downloads << url and "MP4" }
    Ai::VideoGenerator.new(spec: fastwan, deep_infra: Ai::DeepInfraVideo.new(client: http, download: download))
  end

  test "the opening clip is made on FastWan from text, with the look and safety rules, at DeepInfra's cost" do
    http = FakeHttp.new(200, { "video_url" => "/model/inference/clip.mp4", "inference_status" => { "cost" => 0.0225 } })
    downloads = []

    result = generator(http, downloads: downloads).call(prompt: "A ship leaves a harbour at dawn.", style: "cinematic",
                                                        shape: "portrait", duration: 5, resolution: "720p", sound: false)

    model, body = http.posts.first
    assert_equal "FastVideo/FastWan2.2-TI2V-5B-FullAttn-Diffusers", model
    assert_equal({ seconds: 5, resolution: "720p", orientation: "portrait" }, body.except(:prompt))
    assert_includes body[:prompt], "A ship leaves a harbour at dawn."
    assert_includes body[:prompt], Ai::VideoGenerator::NO_MARKS
    assert_equal [ "https://api.deepinfra.com/model/inference/clip.mp4" ], downloads
    assert_equal [ "MP4", "deepinfra", BigDecimal("0.0225") ], [ result.video, result.provider, result.cost_usd ]
  end

  test "a clip sent inline is decoded, and the list price is used when no cost comes back" do
    http = FakeHttp.new(200, { "video_url" => "data:video/mp4;base64,#{Base64.strict_encode64("CLIP")}" })

    result = generator(http).call(prompt: "Rain on a window.", style: "photo", shape: "landscape", duration: 5, resolution: "720p")

    assert_equal [ "CLIP", BigDecimal("0.0225") ], [ result.video, result.cost_usd ]
  end

  test "DeepInfra's errors are raised with its message; an empty balance is out of credits" do
    assert_raises(Ai::Error, match: /model is busy/) do
      generator(FakeHttp.new(500, { "detail" => { "error" => "model is busy" } }))
        .call(prompt: "x", style: "photo", shape: "landscape", duration: 5, resolution: "720p")
    end
    assert_raises(Ai::OutOfCredits) do
      generator(FakeHttp.new(402, { "detail" => "Insufficient balance" }))
        .call(prompt: "x", style: "photo", shape: "landscape", duration: 5, resolution: "720p")
    end
  end

  test "FastWan is the opening clip's engine and isn't offered on Video studio" do
    assert_equal fastwan, Project.new.ai_hook
    assert_nil CreationModels.find("video", "deepinfra-fastwan-2-2")
    assert_equal [ 5, "720p", 5 ], Project.hook_format(fastwan, 9)
  end
end
