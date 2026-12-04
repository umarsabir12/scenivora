require "base64"
require "json"
require "net/http"
require "securerandom"

module Ai
  module ImageProviders
    # Runware's image API (https://runware.ai/docs), default model FLUX.2 [klein] 4B: Apache 2.0, so
    # fine for monetised videos. Called through Ai::ImageGenerator, which adds the style rules; this
    # class only makes the image. Runware reports each task's real cost (includeCost), so no price
    # table is kept here.
    class Runware
      NAME = "runware".freeze
      DEFAULT_MODEL = "runware:400@4".freeze # FLUX.2 [klein] 4B
      URL = "https://api.runware.ai/v1".freeze
      # Klein takes multiples of 16; 1344x768 is the nearest to 16:9 at about one megapixel.
      SIZES = { landscape: [ 1344, 768 ], portrait: [ 768, 1344 ], square: [ 1024, 1024 ], thumbnail: [ 1344, 768 ] }.freeze
      OUT_OF_CREDITS = "insufficientCredits".freeze
      # A model's own safety check refusing the picture ("flagged and rejected by Black Forest Labs's
      # content moderation system").
      MODERATION = /content moderation|invalid content/i
      # Klein copies painters' signatures and faint watermarks into the corners, and ignores "no
      # signature" in the prompt, so this much is cut off every edge (the marks seen sat in the
      # bottom 6%). Renders zoom in further than this anyway.
      BORDER_TRIM = 0.07
      # Only FLUX.2 klein 4B leaves those marks; trimming other models would cut into a thumbnail's title.
      TRIMMED_MODELS = [ DEFAULT_MODEL ].freeze
      # Tries when Runware is busy, waiting about 5, then 10, then 15 seconds between them (plus up to
      # 5 at random, so images started together don't all come back at once).
      MAX_ATTEMPTS = 4
      RETRY_SECONDS = 5
      # "Insufficient available balance. 3.3327 credits are currently reserved for requests in progress":
      # Runware holds money for every request still running (about $2 for a clip), so a low balance
      # turns new ones away until those finish (project 51 lost its clip and two AI images that way).
      BUSY_MESSAGE = /temporarily unavailable|high demand|try again|retry|currently reserved|wait for those requests/i

      # Whether a reply turns the request away for now (busy, or money held for running requests).
      def self.busy?(status, body)
        status == 429 || status >= 500 ||
          Array(body["errors"]).any? { |error| error["message"].to_s.match?(BUSY_MESSAGE) }
      end

      attr_reader :model

      # client: anything with post(tasks) returning [HTTP status, parsed body] (tests).
      # ffmpeg: what trims the border (tests). wait: how to wait between tries (tests). sizes: the
      # model's own [width, height] per shape (config/creation_models.yml), else SIZES.
      def initialize(model: nil, client: nil, ffmpeg: Media::Ffmpeg.new, wait: ->(seconds) { sleep(seconds) }, sizes: nil)
        @model = model.presence || ENV.fetch("RUNWARE_IMAGE_MODEL", DEFAULT_MODEL)
        @sizes = sizes ? sizes.to_h { |shape, size| [ shape.to_sym, size ] } : SIZES
        @client = client
        @ffmpeg = ffmpeg
        @wait = wait
      end

      # Returns [image bytes, content type, cost in USD]. references: pictures as data URIs (an Image
      # studio character) the model keeps the people of; Runware takes them as inputs.referenceImages.
      def generate(prompt:, shape:, references: [])
        width, height = @sizes.fetch(shape) { SIZES.fetch(shape) }
        task = { taskType: "imageInference", model: model, positivePrompt: prompt, width: width, height: height,
                 outputType: "base64Data", outputFormat: "JPG", includeCost: true, numberResults: 1 }
        task[:inputs] = { referenceImages: references } if references.any?
        body = post_until_free(task)
        raise_error(body["errors"]) if body["errors"].present?

        item = Array(body["data"]).first || {}
        raise Ai::Error, "Provider returned no image" if item["imageBase64Data"].blank?

        image = Base64.decode64(item["imageBase64Data"])
        [ TRIMMED_MODELS.include?(model) ? trim_border(image) : image, "image/jpeg", item["cost"].to_d.round(6) ]
      end

      private
        # Runware turns requests away when it's busy ("temporarily unavailable due to high demand"):
        # a video's AI images, started together, all failed in the same second. Each try gets a new
        # taskUUID, since Runware wants them unique. Returns the last reply's body.
        def post_until_free(task)
          attempts = 0
          loop do
            attempts += 1
            status, body = client.post([ task.merge(taskUUID: SecureRandom.uuid) ])
            return body unless self.class.busy?(status, body) && attempts < MAX_ATTEMPTS

            @wait.call(RETRY_SECONDS * attempts + rand(RETRY_SECONDS))
          end
        end

        def trim_border(image)
          Dir.mktmpdir("runware") do |dir|
            input = File.join(dir, "image.jpg")
            File.binwrite(input, image)
            File.binread(@ffmpeg.trim_border(input, File.join(dir, "trimmed.jpg"), fraction: BORDER_TRIM))
          end
        rescue Media::Ffmpeg::Error => e
          raise Ai::Error, "Image generation failed: #{e.message}"
        end

        def client
          @client ||= Http.new
        end

        # Runware answers an empty account with code insufficientCredits (seen with HTTP 400; its docs
        # say 402), so the code decides, not the status.
        def raise_error(errors)
          error = errors.first
          message = "Image generation failed: #{error['message'].presence || error['code']}"
          raise Ai::OutOfCredits, message if error["code"] == OUT_OF_CREDITS
          raise Ai::Error, "Image generation failed: #{Ai::Error::MODERATION_BLOCKED}" if error["message"].to_s.match?(MODERATION)

          raise Ai::Error, message
        end

        # One POST of a task list. Reads the JSON body whatever the status: Runware puts its reasons
        # in the body's errors. action names the work in error messages (Ai::VideoGenerator uses it too).
        class Http
          def initialize(action: "Image generation")
            @action = action
          end

          def post(tasks)
            uri = URI(URL)
            request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json",
                                               "Authorization" => "Bearer #{api_key}")
            request.body = tasks.to_json
            response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 120) do |http|
              http.request(request)
            end
            [ response.code.to_i, JSON.parse(response.body) ]
          rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, JSON::ParserError => e
            raise Ai::Error, "#{@action} failed: Runware could not be reached (#{e.class.name})"
          end

          private
            def api_key
              ENV["RUNWARE_API_KEY"].presence || raise(Ai::Error, "RUNWARE_API_KEY is not set")
            end
        end
    end
  end
end
