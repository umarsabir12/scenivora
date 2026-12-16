require "test_helper"

class NarrationTest < ActiveSupport::TestCase
  # Fake speech: WAV stand-ins, and word timings (seconds into the part, as ms) for each word sent.
  class FakeSpeech
    attr_reader :calls

    def initialize(words: :match)
      @calls = []
      @words = words
    end

    def call(text:, voice:, speed:, format:, timestamps:)
      @calls << { text: text, voice: voice, speed: speed, format: format, timestamps: timestamps }
      words = @words == :match ? text.split.each_with_index.map { |word, index| [ word, index * 300, index * 300 + 250 ] } : @words
      Ai::SpeechGenerator::Result.new(audio: "WAV-#{@calls.size}", provider: "deepinfra", model: "hexgrad/Kokoro-82M",
                                      characters: text.length, cost_usd: BigDecimal("0.0001"), words: words)
    end
  end

  # Fake ffmpeg: each padded part lasts 2 s plus its pauses; the MP3 is as long as the parts.
  class FakeFfmpeg
    attr_reader :pads, :gain

    def initialize(loudness: -21.0)
      @pads = []
      @loudness = loudness
      @lengths = {}
    end

    def pad_audio(input_path, output_path, lead_ms:, tail_ms:)
      @pads << [ lead_ms, tail_ms ]
      @lengths[output_path] = 2_000 + lead_ms + tail_ms
      File.binwrite(output_path, File.binread(input_path))
      output_path
    end

    def concat(paths, output_path)
      @lengths[output_path] = paths.sum { |path| @lengths.fetch(path) }
      File.binwrite(output_path, paths.map { |path| File.binread(path) }.join)
      output_path
    end

    def encode_mp3(input_path, output_path, gain_db:)
      @gain = gain_db
      @lengths[output_path] = @lengths.fetch(input_path)
      File.binwrite(output_path, File.binread(input_path))
      output_path
    end

    def loudness(_path) = @loudness
    def duration_ms(path) = @lengths.fetch(path)
  end

  def build(text, speech: FakeSpeech.new, ffmpeg: FakeFfmpeg.new, pronounce: {})
    Dir.mktmpdir do |dir|
      Narration.new(text, voice: "michael", speed: 1.1, pronounce: pronounce, generator: speech, ffmpeg: ffmpeg).build(dir)
    end
  end

  test "asks for WAV with word timings, a request per paragraph" do
    speech = FakeSpeech.new

    build("The ships sailed in spring.\n\nThey reached the port in May.", speech: speech)

    assert_equal [ "The ships sailed in spring.", "They reached the port in May." ], speech.calls.map { _1[:text] }
    assert speech.calls.all? { |call| call[:format] == "wav" && call[:timestamps] && call[:voice] == "michael" && call[:speed] == 1.1 }
  end

  test "pauses after each paragraph: longer after a short line or question, longest at the end" do
    ffmpeg = FakeFfmpeg.new
    text = [ "Grain ships left the port of Thessaloniki that cold spring, bound for Ireland.",
            "How much arrived?",
            "Nobody wrote down the exact number of sacks that reached the docks at Drogheda.",
            "The ships turned home again before the summer storms began to blow." ].join("\n\n")

    build(text, ffmpeg: ffmpeg)

    assert_equal [ [ 150, 450 ], [ 0, 600 ], [ 0, 450 ], [ 0, 800 ] ], ffmpeg.pads
  end

  test "parts are timed with their pauses, and words land on the voice's own timings" do
    result = build("One two three.\n\nFour five.", ffmpeg: FakeFfmpeg.new)

    first, second = result.timings
    # 150 ms lead, 2 s of speech, 600 ms after a short line; the last part ends on 800 ms.
    assert_equal [ 0, 2_750 ], [ first["start_ms"], first["end_ms"] ]
    assert_equal [ 2_750, 5_550 ], [ second["start_ms"], second["end_ms"] ]
    assert_equal [ [ "One", 150, 400 ], [ "two", 450, 700 ], [ "three.", 750, 1_000 ] ], first["words"]
    assert_equal [ "Four", 2_750, 3_000 ], second["words"].first
    assert_equal 5_550, result.duration_ms
  end

  test "brings the narration to -25 LUFS before the voice chain" do
    ffmpeg = FakeFfmpeg.new(loudness: -21.0)

    build("A short line to measure.", ffmpeg: ffmpeg)

    assert_equal(-4.0, ffmpeg.gain)
  end

  test "sends the pronunciation but keeps the real spelling for the captions" do
    speech = FakeSpeech.new

    result = build("Sultan Abdülmecid sent grain.", speech: speech, pronounce: { "Abdülmecid" => "Abdul-meh-jeed" })

    assert_equal "Sultan Abdul-meh-jeed sent grain.", speech.calls.sole[:text]
    assert_equal %w[Sultan Abdülmecid sent grain.], result.timings.first["words"].map(&:first)
  end

  test "leaves the words out when the voice's words don't pair up with the script's" do
    result = build("Eighteen forty-seven was hard.", speech: FakeSpeech.new(words: [ [ "Eighteen", 0, 200 ] ]))

    assert_not result.timings.first.key?("words")
  end

  test "adds up the characters and cost of every part" do
    result = build("One.\n\nTwo.")

    assert_equal 8, result.characters
    assert_equal BigDecimal("0.0002"), result.cost_usd
  end
end
