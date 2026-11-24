require "net/http"
require "json"

module Youtube
  # JSON over HTTPS for Google's sign-in and the YouTube API. Google's own error message is kept,
  # since it says what to fix ("invalid_grant", "redirect_uri_mismatch", "quotaExceeded").
  module Http
    def self.post(url, form)
      uri = URI(url)
      request = Net::HTTP::Post.new(uri)
      request.set_form_data(form)
      perform(uri, request)
    end

    def self.get(url, params, access_token:)
      uri = URI(url)
      uri.query = URI.encode_www_form(params)
      perform(uri, Net::HTTP::Get.new(uri, "Authorization" => "Bearer #{access_token}"))
    end

    def self.perform(uri, request)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30) { |http| http.request(request) }
      data = response.body.present? ? JSON.parse(response.body) : {}
      raise Error, "Google refused the request: #{message(data, response)}" unless response.is_a?(Net::HTTPSuccess)

      data
    rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, JSON::ParserError => e
      raise Error, "Google could not be reached: #{e.message}"
    end

    def self.message(data, response)
      error = data["error"]
      text = error.is_a?(Hash) ? error["message"] : [ error, data["error_description"] ].compact.join(": ")
      text.presence || "HTTP #{response.code}"
    end
  end
end
