require "base64"
require "json"
require "net/http"

module Ai
  # Makes a clip on DeepInfra (https://deepinfra.com/docs), used for the opening clip with FastWan
  # 2.2 (Apache 2.0): $0.0225 for a 5-second 720p clip, against $0.10 to $0.20 on Runware's cheapest.
  # Text only, always 5 seconds; the request waits for the clip (a few seconds), no polling. Called
  # through Ai::VideoGenerator, which writes the prompt with the look and the safety rules.
  class DeepInfraVideo
    PROVIDER = "deepinfra".freeze
    BASE_URL = "https://api.deepinfra.com".freeze
    URL = "#{BASE_URL}/v1/inference".freeze
    # FastWan's list price per 5-second clip, for when a reply leaves out its cost.
    CLIP_PRICES = { "720p" => "0.0225", "480p" => "0.01125" }.freeze

    # client: anything with post(model, body) returning [HTTP status, parsed body] (tests).
    # download: url -> bytes (tests).
    def initialize(client: nil, download: nil)
      @client = client || Http.new
      @download = download
    end

    # Returns [video bytes, cost in dollars or nil when DeepInfra doesn't say].
    def call(model:, prompt:, resolution:, orientation:, seconds:)
      status, body = @client.post(model, { prompt: prompt, seconds: seconds, resolution: resolution, orientation: orientation })
      raise_error(status, body) unless status == 200

      url = body["video_url"].presence || raise(Ai::Error, "Video generation failed: DeepInfra returned no clip")
      [ video(url), body.dig("inference_status", "cost")&.to_d ]
    end

    private
      # The clip comes as a data URL, a path on DeepInfra, or a full URL.
      def video(url)
        return Base64.decode64(url.split(",", 2).last) if url.start_with?("data:")

        url = "#{BASE_URL}#{url}" if url.start_with?("/")
        @download ? @download.call(url) : Http.new.get(url)
      end

      def raise_error(status, body)
        detail = body.is_a?(Hash) ? body["detail"] : nil
        detail = detail["error"] if detail.is_a?(Hash)
        message = "Video generation failed: #{detail.presence || "DeepInfra answered #{status}"}"
        raise Ai::OutOfCredits, message if status == 402 || detail.to_s.match?(/balance|payment|credit/i)

        raise Ai::Error, message
      end

      class Http
        def post(model, body)
          uri = URI("#{URL}/#{model}")
          request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "Authorization" => "bearer #{api_key}")
          request.body = body.to_json
          response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 300) do |http|
            http.request(request)
          end
          [ response.code.to_i, JSON.parse(response.body) ]
        rescue JSON::ParserError
          [ response.code.to_i, {} ]
        rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout => e
          raise Ai::Error, "Video generation failed: DeepInfra could not be reached (#{e.class.name})"
        end

        def get(url)
          uri = URI(url)
          request = Net::HTTP::Get.new(uri)
          request["Authorization"] = "bearer #{api_key}" if uri.host == URI(BASE_URL).host
          response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 10, read_timeout: 120) do |http|
            http.request(request)
          end
          raise Ai::Error, "Video generation failed: the finished clip could not be downloaded" unless response.is_a?(Net::HTTPSuccess)

          response.body
        rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout => e
          raise Ai::Error, "Video generation failed: the finished clip could not be downloaded (#{e.class.name})"
        end

        private
          def api_key
            ENV["DEEPINFRA_API_KEY"].presence || raise(Ai::Error, "DEEPINFRA_API_KEY is not set")
          end
      end
  end
end
