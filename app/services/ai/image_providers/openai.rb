require "base64"

module Ai
  module ImageProviders
    # OpenAI's image API (gpt-image-2.6-flare; gpt-image-1-mini until OpenAI shut it down on 2026-12-01). Called through Ai::ImageGenerator, which adds the style
    # rules; this class only makes the image and works out its cost.
    class Openai
      NAME = "openai".freeze
      DEFAULT_MODEL = "gpt-image-2.6-flare".freeze
      # The sizes made for each shape. 2.6 takes custom sizes in multiples of 16, so a thumbnail is a
      # true 16:9.
      SIZES = { landscape: "1536x1024", portrait: "1024x1536", square: "1024x1024", thumbnail: "1536x864" }.freeze
      QUALITY = "medium".freeze

      # USD per one million tokens, from OpenAI's pricing page (2.6 checked 2026-12-04).
      PRICING_PER_MILLION = {
        "gpt-image-2.6-flare" => { text_input: 5.00, image_input: 8.00, image_output: 30.00 },
        "gpt-image-2.6-sunburst" => { text_input: 5.00, image_input: 8.00, image_output: 30.00 },
        "gpt-image-1-mini" => { text_input: 2.00, image_input: 2.50, image_output: 8.00 }
      }.freeze

      attr_reader :model

      def initialize(model: nil, client: nil)
        @model = model.presence || ENV.fetch("OPENAI_IMAGE_MODEL", DEFAULT_MODEL)
        @client = client
      end

      # Returns [image bytes, content type, cost in USD].
      def generate(prompt:, shape:)
        response = client.images.generate(parameters: {
          model: model, prompt: prompt, size: SIZES.fetch(shape), quality: QUALITY, n: 1
        })

        encoded = response.dig("data", 0, "b64_json")
        raise Ai::Error, "Provider returned no image" if encoded.blank?

        [ Base64.decode64(encoded), "image/png", cost_for(response.fetch("usage", {})) ]
      rescue OpenAI::Error, Faraday::Error => e
        raise Ai::Error.from(e, "Image generation failed")
      end

      private
        def client
          @client ||= Ai::OpenaiClient.build
        end

        def cost_for(usage)
          prices = PRICING_PER_MILLION.fetch(model) do
            Rails.logger.warn("No image pricing configured for #{model}; recording $0 cost")
            return 0.to_d
          end

          details = usage.fetch("input_tokens_details", {})
          text_tokens = details.fetch("text_tokens", usage.fetch("input_tokens", 0))
          image_input_tokens = details.fetch("image_tokens", 0)
          output_tokens = usage.fetch("output_tokens", 0)

          total = text_tokens * prices[:text_input] + image_input_tokens * prices[:image_input] +
                  output_tokens * prices[:image_output]
          (total / 1_000_000).to_d.round(6)
        end
    end
  end
end
