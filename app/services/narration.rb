require "tmpdir"

# Makes a narration from a script, as the voice guide says (docs/VOICE.md): one request per
# paragraph (NarrationParts), each as WAV with its words' timings, a pause after each paragraph,
# the parts joined as WAV and encoded to MP3 once. Joining MP3s left padding at every join.
class Narration
  # Silence before the first word, after a paragraph, after a short line or question, and at the end:
  # from one word to the next, as heard.
  LEAD_MS = 150
  PAUSE_MS = 450
  BEAT_MS = 600
  END_MS = 800
  SHORT_WORDS = 8
  # Kokoro starts each part with about 175 ms of silence and ends it with about 125 ms, which the
  # pauses came on top of: project 59's paragraphs were 650-825 ms apart, not 450-600 (2026-12-17).
  # Each part is cut to its words (from Kokoro's word timings) with these margins, so a consonant's
  # tail isn't clipped, and the pauses are shortened by them.
  EDGE_BEFORE_MS = 50
  EDGE_AFTER_MS = 100
  # Kokoro's voices measured -25 to -21 LUFS (2026-12-17). Each narration is brought to -25 first,
  # the level Media::Ffmpeg::VOICE_CHAIN was tuned on, so every voice goes through it the same way.
  TARGET_LUFS = -25.0
  MAX_GAIN_DB = 10.0

  # timings: one entry per part, as GenerateVoiceJob stores them; "words" when the voice's words
  # matched the script's ([[word, start_ms, end_ms], ...] over the whole narration).
  Result = Data.define(:path, :duration_ms, :timings, :characters, :cost_usd)

  # progress: called with (index, count) before each part.
  def initialize(text, voice:, speed:, pronounce: {}, generator: Ai::SpeechGenerator.new, ffmpeg: Media::Ffmpeg.new, progress: nil)
    @parts = NarrationParts.new(text, limit: Ai::SpeechGenerator::MAX_INPUT_CHARACTERS).parts
    @voice = voice
    @speed = speed
    @pronounce = pronounce || {}
    @generator = generator
    @ffmpeg = ffmpeg
    @progress = progress
  end

  # Writes narration.mp3 in dir.
  def build(dir)
    raise Ai::Error, "There is no narration to voice." if @parts.empty?

    made = @parts.each_with_index.map { |text, index| voice_part(dir, text, index) }
    joined = File.join(dir, "joined.wav")
    path = File.join(dir, "narration.mp3")
    @ffmpeg.concat(made.map { |part| part[:path] }, joined)
    @ffmpeg.encode_mp3(joined, path, gain_db: gain(joined))
    duration_ms = @ffmpeg.duration_ms(path)
    Result.new(path: path, duration_ms: duration_ms, timings: timings(made, duration_ms),
               characters: made.sum { |part| part[:result].characters }, cost_usd: made.sum { |part| part[:result].cost_usd })
  end

  private
    def voice_part(dir, text, index)
      @progress&.call(index, @parts.size)
      result = @generator.call(text: Pronunciations.apply(text, @pronounce), voice: @voice, speed: @speed, format: "wav", timestamps: true)
      raw = File.join(dir, format("part-%03d.wav", index + 1))
      File.binwrite(raw, result.audio)
      trim = speech_span(result)
      lead = index.zero? ? LEAD_MS : 0
      tail = pause_after(text, index)
      if trim
        lead = [ lead - EDGE_BEFORE_MS, 0 ].max
        # The next part starts EDGE_BEFORE_MS before its first word; the last has no next part.
        tail = [ tail - EDGE_AFTER_MS - (index == @parts.size - 1 ? 0 : EDGE_BEFORE_MS), 0 ].max
      end
      path = File.join(dir, format("padded-%03d.wav", index + 1))
      @ffmpeg.pad_audio(raw, path, lead_ms: lead, tail_ms: tail, trim: trim)
      # offset_ms: where the voice's own 0 ms falls in the padded part, for its word timings.
      { text: text, path: path, result: result, offset_ms: lead - (trim ? trim[0] : 0), ms: @ffmpeg.duration_ms(path) }
    end

    # [from_ms, to_ms] of the part's speech with its margins, or nil without word timings (the part
    # is then kept whole).
    def speech_span(result)
      spoken = Array(result.words).select { |text, _, _| text.to_s.match?(/[\p{L}\p{N}]/) }
      return if spoken.empty?

      [ [ spoken.first[1] - EDGE_BEFORE_MS, 0 ].max, spoken.last[2] + EDGE_AFTER_MS ]
    end

    def pause_after(text, index)
      return END_MS if index == @parts.size - 1

      text.end_with?("?") || text.split.size <= SHORT_WORDS ? BEAT_MS : PAUSE_MS
    end

    def gain(path)
      measured = @ffmpeg.loudness(path)
      measured ? (TARGET_LUFS - measured).clamp(-MAX_GAIN_DB, MAX_GAIN_DB).round(1) : 0.0
    end

    # Each part's start and end, scaled to the MP3's length (its encoder adds a few milliseconds).
    def timings(made, total_ms)
      scale = made.sum { |part| part[:ms] }.then { |sum| sum.positive? ? total_ms.to_f / sum : 1.0 }
      start_ms = 0
      made.each_with_index.map do |part, index|
        end_ms = index == made.size - 1 ? total_ms : start_ms + (part[:ms] * scale).round
        timing = { "text" => part[:text], "start_ms" => start_ms, "end_ms" => end_ms }
        words = script_words(part, start_ms, scale)
        timing["words"] = words if words
        start_ms = end_ms
        timing
      end
    end

    # The voice's word timings under the script's own words (the voice may have said a pronunciation
    # instead), or nil when they don't pair up one to one; the captions then measure pauses instead.
    def script_words(part, start_ms, scale)
      spoken = Array(part[:result].words).select { |text, _, _| text.to_s.match?(/[\p{L}\p{N}]/) }
      written = part[:text].split
      return if spoken.empty? || spoken.size != written.size

      written.zip(spoken).map do |word, (_, from, to)|
        [ word, start_ms + ((part[:offset_ms] + from) * scale).round, start_ms + ((part[:offset_ms] + to) * scale).round ]
      end
    end
end
