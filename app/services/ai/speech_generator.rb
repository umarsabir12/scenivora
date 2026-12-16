require "base64"
require "json"
require "net/http"

module Ai
  # The only place that talks to a text-to-speech provider: Kokoro-82M on DeepInfra (Apache 2.0).
  # Callers depend on Result and Error, so the provider can be swapped by changing this class.
  # Request and response fields: DeepInfra's schema (api.deepinfra.com/models/hexgrad/Kokoro-82M).
  class SpeechGenerator
    Error = Ai::Error

    # words: [[text, start_ms, end_ms], ...] as spoken, when timestamps were asked for.
    Result = Data.define(:audio, :provider, :model, :characters, :cost_usd, :words) do
      def initialize(words: nil, **rest) = super
    end

    PROVIDER = "deepinfra".freeze
    MODEL = "hexgrad/Kokoro-82M".freeze
    URL = "https://api.deepinfra.com/v1/inference".freeze
    # The schema allows 10,000, but one paragraph per request reads more naturally and gets its own
    # timing (the voice guide, docs/VOICE.md): a longer paragraph is split at sentences.
    MAX_INPUT_CHARACTERS = 1_000
    SPEED_RANGE = (0.25..4.0).freeze
    # The narration speed a video starts with: 1.1 for long videos, 1.3 for Shorts (the guide; our
    # Shorts pipeline settled on 1.35 after "still too slow").
    LONG_SPEED = 1.1
    SHORT_SPEED = 1.3
    # USD per one million input characters (deepinfra.com, 2026-12-17), for when a reply leaves out
    # its cost.
    PRICE_PER_MILLION_CHARACTERS = 0.99

    # Voice name => what the picker says about it. The voice guide's five (tested against tts-1 on the
    # same script) come first, then every other English voice Kokoro has, best first by the model's
    # own grades (huggingface.co/hexgrad/Kokoro-82M, VOICES.md). Its other 26 voices are for other
    # languages and mispronounce English.
    VOICES = {
      "michael" => "American man, calm and warm · history documentaries",
      "fenrir" => "American man, deeper and dramatic · tension, war, mystery",
      "george" => "British narrator · UK topics, classic documentary",
      "puck" => "American man, energetic · Shorts",
      "onyx" => "American man, deep",
      "heart" => "American woman · grade A",
      "bella" => "American woman · grade A-",
      "nicole" => "American woman · grade B-",
      "emma" => "British woman · grade B-",
      "aoede" => "American woman · grade C+",
      "kore" => "American woman · grade C+",
      "sarah" => "American woman · grade C+",
      "alloy" => "American woman · grade C",
      "nova" => "American woman · grade C",
      "isabella" => "British woman · grade C",
      "fable" => "British man · grade C",
      "sky" => "American woman · grade C-",
      "lewis" => "British man · grade D+",
      "jessica" => "American woman · grade D",
      "river" => "American woman · grade D",
      "echo" => "American man · grade D",
      "eric" => "American man · grade D",
      "liam" => "American man · grade D",
      "alice" => "British woman · grade D",
      "lily" => "British woman · grade D",
      "daniel" => "British man · grade D",
      "santa" => "American man · grade D-",
      "adam" => "American man · grade F+"
    }.freeze
    PRESETS = {
      "heart" => "af_heart",
      "bella" => "af_bella",
      "nicole" => "af_nicole",
      "emma" => "bf_emma",
      "aoede" => "af_aoede",
      "kore" => "af_kore",
      "sarah" => "af_sarah",
      "fenrir" => "am_fenrir",
      "michael" => "am_michael",
      "puck" => "am_puck",
      "alloy" => "af_alloy",
      "nova" => "af_nova",
      "isabella" => "bf_isabella",
      "fable" => "bm_fable",
      "george" => "bm_george",
      "sky" => "af_sky",
      "lewis" => "bm_lewis",
      "jessica" => "af_jessica",
      "river" => "af_river",
      "echo" => "am_echo",
      "eric" => "am_eric",
      "liam" => "am_liam",
      "onyx" => "am_onyx",
      "alice" => "bf_alice",
      "lily" => "bf_lily",
      "daniel" => "bm_daniel",
      "santa" => "am_santa",
      "adam" => "am_adam"
    }.freeze
    # OpenAI voices that older projects were saved with and Kokoro has no voice of that name for =>
    # the Kokoro voice that now reads them (alloy, echo, fable, nova and onyx are Kokoro voices too).
    REPLACED_VOICES = { "ash" => "michael", "coral" => "bella", "sage" => "emma", "shimmer" => "heart" }.freeze

    # The voice a stored name means today, or nil for a name that was never a voice.
    def self.current_voice(name)
      REPLACED_VOICES.fetch(name, name).presence_in(VOICES.keys)
    end

    # client: anything with post(model, body) returning [HTTP status, parsed body] (tests).
    def initialize(client: nil)
      @client = client || Http.new
    end

    # format: "wav" for narration that's joined and encoded once (Narration), "mp3" for a single
    # clip. timestamps: true returns each spoken word's start and end.
    def call(text:, voice:, speed: 1.0, format: "mp3", timestamps: false)
      name = self.class.current_voice(voice) || raise(Error, "Unknown voice: #{voice}")
      raise Error, "Text is #{text.length} characters; the limit is #{MAX_INPUT_CHARACTERS}" if text.length > MAX_INPUT_CHARACTERS

      request = { text: text, preset_voice: [ PRESETS.fetch(name) ], speed: speed, output_format: format }
      request[:return_timestamps] = true if timestamps
      status, body = @client.post(MODEL, request)
      raise_error(status, body) unless status == 200

      # Binary fields come back as base64, with or without a data: prefix.
      audio = body["audio"].to_s.split(",", 2).last.to_s
      raise Error, "Provider returned no audio" if audio.blank?

      cost = body.dig("inference_status", "cost") || (text.length * PRICE_PER_MILLION_CHARACTERS / 1_000_000)
      Result.new(audio: Base64.decode64(audio), provider: PROVIDER, model: MODEL, characters: text.length,
                 cost_usd: cost.to_d.round(6), words: (words(body) if timestamps))
    end

    private
      def words(body)
        Array(body["words"]).filter_map do |word|
          [ word["text"].to_s, (word["start"].to_f * 1000).round, (word["end"].to_f * 1000).round ] if word.is_a?(Hash)
        end
      end

      def raise_error(status, body)
        detail = body.is_a?(Hash) ? body["detail"] : nil
        detail = detail["error"] if detail.is_a?(Hash)
        message = "Speech generation failed: #{detail.presence || "DeepInfra answered #{status}"}"
        raise Ai::OutOfCredits, message if status == 402 || detail.to_s.match?(/balance|payment|credit/i)

        raise Error, message
      end

      class Http
        def post(model, body)
          key = ENV["DEEPINFRA_API_KEY"].presence || raise(Ai::Error, "DEEPINFRA_API_KEY is not set")
          uri = URI("#{URL}/#{model}")
          request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "Authorization" => "bearer #{key}")
          request.body = body.to_json
          response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 300) do |http|
            http.request(request)
          end
          [ response.code.to_i, JSON.parse(response.body) ]
        rescue JSON::ParserError
          [ response.code.to_i, {} ]
        rescue SocketError, SystemCallError, OpenSSL::SSL::SSLError, Net::OpenTimeout, Net::ReadTimeout => e
          raise Ai::Error, "Speech generation failed: DeepInfra could not be reached (#{e.class.name})"
        end
      end
  end
end
