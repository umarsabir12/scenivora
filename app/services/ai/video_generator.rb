require "base64"
require "net/http"
require "securerandom"

module Ai
  # Makes one short AI clip for the Video studio tool with a video model on Runware (FLUX 3 Video,
  # Wan 3.0, LTX-2.3 Fast, MiniMax H3 Lite), or the opening clip on DeepInfra (Ai::DeepInfraVideo). Each model's sizes, lengths and fixed settings come from
  # its entry in config/creation_models.yml, since they differ (LTX wants multiples of 64, MiniMax
  # takes no width/height with a starting picture). Like Ai::ImageGenerator, it adds the look and
  # the safety rules to every prompt. A clip takes Runware a minute or two, so the task is sent async
  # and polled. Measured 2026-11-18 (FLUX): 5 s at 720p cost $0.8571 and took 80-100 s, 24 fps.
  class VideoGenerator
    PROVIDER = "runware".freeze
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
                      "colour: clearly a drawing in motion.",
      "stickman" => "A simple animated stick-figure cartoon: round heads, single black lines for bodies, on a plain " \
                    "off-white background.",
      "whiteboard" => "A whiteboard animation: marker line drawings appearing and moving on a plain white background " \
                      "that fills the frame, never a filmed board or room, " \
                      "with no words or labels.",
      "cartoon" => "A flat 2D cartoon animation with bold outlines, bright flat colours and simple shapes.",
      "anime" => "Hand-drawn anime-style animation with clean line art, cel shading and painted backgrounds.",
      "comic" => "A moving comic-book panel with bold ink outlines, halftone dots and strong flat colours, with no " \
                 "speech bubbles or words.",
      "animated_3d" => "3D animated film footage with soft, rounded stylised characters and warm cinematic lighting.",
      "clay" => "Stop-motion clay animation with handmade plasticine characters and sets.",
      "pixel" => "Retro 16-bit pixel-art animation with a limited colour palette."
    }.freeze
    NO_MARKS = "No text, captions, signs, logos, watermarks or signatures; flags and banners are plain, with no " \
               "writing or symbols. No graphic violence, blood or injuries.".freeze

    Result = Data.define(:video, :content_type, :provider, :model, :cost_usd)

    attr_reader :spec

    # spec: a CreationModels video model; the first one by default. client: anything with
    # post(tasks) returning [HTTP status, parsed body] (tests). wait: how to wait between polls
    # (tests). download: url -> bytes (tests). deep_infra: an Ai::DeepInfraVideo (tests).
    def initialize(spec: CreationModels.for("video").first, client: nil, wait: ->(seconds) { sleep(seconds) }, download: nil,
                   deep_infra: nil)
      @spec = spec
      @client = client
      @deep_infra = deep_infra
      @wait = wait
      @download = download || method(:fetch)
    end

    # image: optional bytes of the picture the clip starts from, with its content type.
    # real_person: the clip stands in for a real, named person (a documentary's opening), so it isn't told
    # the people are made up; their face may show (only Islamic revered figures are hidden, and they
    # get no clip). Otherwise people are made up. custom_style: the words for the "custom" look.
    def call(prompt:, style:, shape:, duration:, resolution:, sound: true, image: nil, image_type: "image/jpeg", real_person: false,
             custom_style: nil)
      rules = style_rules(style, custom_style)
      if prompt.match?(ImageGenerator::PEOPLE_WORDS)
        rules = "#{rules} #{ImageGenerator::ANONYMOUS_RULE}" unless real_person
      end
      width, height = spec.sizes.to_h.fetch(resolution) { raise ArgumentError, "Unknown quality: #{resolution}" }
                          .fetch(shape) { raise ArgumentError, "Unknown shape: #{shape}" }
      raise ArgumentError, "Unknown length: #{duration}" unless spec.durations.include?(duration)

      text = "#{prompt.strip}\n\n#{rules} #{NO_MARKS}"
      return deep_infra_clip(text, resolution, shape, duration) if spec.provider == DeepInfraVideo::PROVIDER

      task = { taskType: "videoInference", model: spec.model,
               positivePrompt: text, duration: duration,
               outputFormat: "MP4", includeCost: true, deliveryMethod: "async" }
      # With a starting picture some engines take the quality instead of a size (picture_sets_size),
      # and Kling takes neither: the clip has the picture's shape (picture_drops_size).
      if image && spec.picture_sets_size
        task[:resolution] = resolution
      elsif !(image && spec.picture_drops_size)
        task.merge!(width: width, height: height)
      end
      settings = spec.settings.to_h
      settings = settings.merge("audio" => sound) if spec.audio && spec.sound_setting.blank?
      task[:settings] = settings.transform_keys(&:to_sym) if settings.any?
      # Veo and Kling switch sound in providerSettings (sound_setting, e.g. "google.generateAudio").
      if spec.audio && spec.sound_setting.present?
        provider, name = spec.sound_setting.split(".", 2)
        task[:providerSettings] = { provider.to_sym => { name.to_sym => sound } }
      end
      task[:inputs] = { frameImages: [ "data:#{image_type};base64,#{Base64.strict_encode64(image)}" ] } if image

      task_uuid, body = submit(task)
      raise_error(body["errors"]) if body["errors"].present?

      item = finished_task(task_uuid)
      Result.new(video: @download.call(item["videoURL"]), content_type: "video/mp4", provider: PROVIDER, model: spec.model,
                 cost_usd: item["cost"].to_d.round(6))
    end

    private
      def style_rules(style, custom_style)
        if style == ImageGenerator::CUSTOM_LOOK && custom_style.present?
          return "Animated in this style, never live footage unless the style asks for it: " \
                 "#{custom_style.to_s.squish.first(ImageGenerator::MAX_CUSTOM_STYLE)}."
        end

        STYLE_RULES.fetch(style) { raise ArgumentError, "Unknown video style: #{style}" }
      end

      # Sends the task, trying again while Runware turns it away for now (ImageProviders::Runware.busy?),
      # each time with a new taskUUID. Returns [the last taskUUID, the last reply's body].
      def submit(task)
        attempts = 0
        loop do
          attempts += 1
          task_uuid = SecureRandom.uuid
          status, body = client.post([ task.merge(taskUUID: task_uuid) ])
          return [ task_uuid, body ] unless ImageProviders::Runware.busy?(status, body) && attempts < ImageProviders::Runware::MAX_ATTEMPTS

          @wait.call(ImageProviders::Runware::RETRY_SECONDS * attempts)
        end
      end

      # Text only: DeepInfra's engines here take no starting picture or sound switch. Its own cost
      # when it says, else the list price (DeepInfraVideo::CLIP_PRICES).
      def deep_infra_clip(prompt, resolution, shape, duration)
        video, cost = (@deep_infra || DeepInfraVideo.new).call(model: spec.model, prompt: prompt, resolution: resolution,
                                                                orientation: shape, seconds: duration)
        Result.new(video: video, content_type: "video/mp4", provider: DeepInfraVideo::PROVIDER, model: spec.model,
                   cost_usd: (cost || DeepInfraVideo::CLIP_PRICES.fetch(resolution, 0).to_d).round(6))
      end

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
