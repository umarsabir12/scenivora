require "test_helper"

class Ai::SpeechGeneratorTest < ActiveSupport::TestCase
  class FakeClient
    attr_reader :model, :body

    def initialize(status: 200, response: { "audio" => "data:audio/mp3;base64,#{Base64.strict_encode64("MP3-BYTES")}" })
      @status = status
      @response = response
    end

    def post(model, body)
      @model = model
      @body = body
      [ @status, @response ]
    end
  end

  def generate(client, text: "Hello.", voice: "heart", speed: 1.0)
    Ai::SpeechGenerator.new(client: client).call(text: text, voice: voice, speed: speed)
  end

  test "returns the audio with characters and the listed price when the reply has no cost" do
    result = generate(FakeClient.new, text: "a" * 1_000)

    assert_equal "MP3-BYTES", result.audio
    assert_equal 1_000, result.characters
    assert_equal BigDecimal("0.00099"), result.cost_usd
    assert_equal "deepinfra", result.provider
  end

  test "records the cost the provider reports" do
    client = FakeClient.new(response: { "audio" => Base64.strict_encode64("X"), "inference_status" => { "cost" => 0.0005 } })

    assert_equal BigDecimal("0.0005"), generate(client).cost_usd
  end

  test "sends the preset voice, speed and mp3 format" do
    client = FakeClient.new

    generate(client, voice: "george", speed: 0.9)

    assert_equal "hexgrad/Kokoro-82M", client.model
    assert_equal({ text: "Hello.", preset_voice: [ "bm_george" ], speed: 0.9, output_format: "mp3" }, client.body)
  end

  test "asks for timestamps and returns each word's start and end in milliseconds" do
    client = FakeClient.new(response: { "audio" => Base64.strict_encode64("WAV"),
                                        "words" => [ { "id" => 0, "text" => "Hello", "start" => 0.1, "end" => 0.42 } ] })

    result = Ai::SpeechGenerator.new(client: client).call(text: "Hello", voice: "michael", format: "wav", timestamps: true)

    assert_equal({ text: "Hello", preset_voice: [ "am_michael" ], speed: 1.0, output_format: "wav", return_timestamps: true }, client.body)
    assert_equal [ [ "Hello", 100, 420 ] ], result.words
  end

  test "reads an older project's OpenAI voice with its replacement" do
    client = FakeClient.new

    generate(client, voice: "ash")

    assert_equal [ "am_michael" ], client.body[:preset_voice]
  end

  test "every voice has a preset and every replacement is a voice" do
    assert_equal Ai::SpeechGenerator::VOICES.keys.sort, Ai::SpeechGenerator::PRESETS.keys.sort
    assert_empty Ai::SpeechGenerator::REPLACED_VOICES.values - Ai::SpeechGenerator::VOICES.keys
  end

  test "rejects unknown voices and text over the limit" do
    assert_match "Unknown voice", assert_raises(Ai::Error) { generate(FakeClient.new, voice: "nobody") }.message

    text = "a" * (Ai::SpeechGenerator::MAX_INPUT_CHARACTERS + 1)
    assert_match "limit is", assert_raises(Ai::Error) { generate(FakeClient.new, text: text) }.message
  end

  test "raises on an error reply, no credit, or no audio" do
    assert_match "DeepInfra answered 500", assert_raises(Ai::Error) { generate(FakeClient.new(status: 500, response: {})) }.message
    assert_raises(Ai::OutOfCredits) { generate(FakeClient.new(status: 402, response: {})) }
    assert_match "no audio", assert_raises(Ai::Error) { generate(FakeClient.new(response: { "audio" => nil })) }.message
  end
end
