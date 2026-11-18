require "base64"
require "net/http"
require "securerandom"

module Ai
  # Makes one short AI clip for the Create video tool with FLUX 3 Video on Runware
  # (https://runware.ai/docs/models/bfl-flux-3-video). Like Ai::ImageGenerator, it adds the look and
  # the safety rules to every prompt. A clip takes Runware a minute or two, so the task is sent async
  # and polled. Measured 2026-11-18: 5 s at 720p cost $0.8571 and took 80-100 s, 1280x704 at 24 fps.
  class VideoGenerator
    PROVIDER = "runware".freeze
    DEFAULT_MODEL = "bfl:flux@3-video".freeze
    # The only sizes FLUX 3 Video takes, by quality and shape.
    SIZES = {
      "720p" => { "landscape" => [ 1280, 704 ], "portrait" => [ 704, 1280 ], "square" => [ 960, 960 ] },
      "1080p" => { "landscape" => [ 1920, 1088 ], "portrait" => [ 1088, 1920 ], "square" => [ 1440, 1440 ] }
    }.freeze
    DURATIONS = [ 5, 10, 15, 20 ].freeze
    POLL_SECONDS = 8
    MAX_WAIT_SECONDS = 15 * 60

    # The image looks (Ai::ImageGenerator::LOOKS), described as moving footage.
    STYLE_RULES = {
      "photo" => "Realistic documentary footage with natural light and colour.",
      "cinematic" => "Cinematic film footage: colour-graded, dramatic natural light, shallow depth of field, " \
                     "widescreen framing.",
      "vintage" => "Authentic-looking vintage archive film from the era described: black-and-white or faded " \
                   "sepia, film grain, slight flicker and vignetting.",
      "illustration" => "An animated oil painting with visible brush strokes: clearly a painting in motion, " \
                        "never live footage.",
      "watercolor" => "An animated ink-and-watercolour illustration with loose ink lines and soft washes of " \
                      "colour: clearly a drawing in motion."
    }.freeze
    NO_MARKS = "No text, captions, signs, logos, watermarks or signatures; flags and banners are plain, with no " \
               "writing or symbols. No graphic violence, blood or injuries.".freeze

    Result = Data.define(:video, :content_type, :provider, :model, :cost_usd)

    attr_reader :model

    # client: anything with post(tasks) returning [HTTP status, parsed body] (tests).
    # wait: how to wait between polls (tests). download: url -> bytes (tests).
    def initialize(model: nil, client: nil, wait: ->(seconds) { sleep(seconds) }, download: nil)
      @model = model.presence || DEFAULT_MODEL
      @client = client
      @wait = wait
      @download = download || method(:fetch)
    end

    # image: optional bytes of the picture the clip starts from, with its content type.
    def call(prompt:, style:, shape:, duration:, resolution:, sound: true, image: nil, image_type: "image/jpeg")
      rules = STYLE_RULES.fetch(style) { raise ArgumentError, "Unknown video style: #{style}" }
      rules = "#{rules} #{ImageGenerator::ANONYMOUS_RULE}" if prompt.match?(ImageGenerator::PEOPLE_WORDS)
      width, height = SIZES.fetch(resolution) { raise ArgumentError, "Unknown quality: #{resolution}" }
                           .fetch(shape) { raise ArgumentError, "Unknown shape: #{shape}" }
      raise ArgumentError, "Unknown length: #{duration}" unless DURATIONS.include?(duration)

      task_uuid = SecureRandom.uuid
      task = { taskType: "videoInference", taskUUID: task_uuid, model: model,
               positivePrompt: "#{prompt.strip}\n\n#{rules} #{NO_MARKS}", duration: duration, width: width, height: height,
               settings: { audio: sound, safetyTolerance: 2 }, outputFormat: "MP4", includeCost: true, deliveryMethod: "async" }
      task[:inputs] = { frameImages: [ "data:#{image_type};base64,#{Base64.strict_encode64(image)}" ] } if image

      _status, body = client.post([ task ])
      raise_error(body["errors"]) if body["errors"].present?

      item = finished_task(task_uuid)
      Result.new(video: @download.call(item["videoURL"]), content_type: "video/mp4", provider: PROVIDER, model: model,
                 cost_usd: item["cost"].to_d.round(6))
    end

    private
      def finished_task(task_uuid)
        waited = 0
        loop do
          raise Ai::Error, "Video generation failed: it took longer than #{MAX_WAIT_SECONDS / 60} minutes" if waited >= MAX_WAIT_SECONDS

          @wait.call(POLL_SECONDS)
          waited += POLL_SECONDS
          _status, body = client.post([ { taskType: "getResponse", taskUUID: task_uuid } ])
          raise_error(body["errors"]) if body["errors"].present?

          item = Array(body["data"]).find { |data| data["taskUUID"] == task_uuid }
          next unless item
          raise Ai::Error, "Video generation failed: #{item['message'].presence || 'Runware could not make it'}" if item["status"] == "error"
          return item if item["videoURL"].present?
        end
      end

      def fetch(url)
        response = Net::HTTP.get_response(URI(url))
        raise Ai::Error, "Video generation failed: the finished clip could not be downloaded" unless response.is_a?(Net::HTTPSuccess)

        response.body
      rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout => e
        raise Ai::Error, "Video generation failed: the finished clip could not be downloaded (#{e.class.name})"
      end

      def client
        @client ||= ImageProviders::Runware::Http.new(action: "Video generation")
      end

      def raise_error(errors)
        error = errors.first
        message = "Video generation failed: #{error['message'].presence || error['code']}"
        raise Ai::OutOfCredits, message if error["code"] == ImageProviders::Runware::OUT_OF_CREDITS

        raise Ai::Error, message
      end
  end
end
