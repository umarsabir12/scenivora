require "net/http"
require "json"

module Youtube
  # The YouTube upload calls over HTTPS: a resumable upload (start a session, then send the file in
  # one request, streamed from disk) and a thumbnail upload. Google's own error message is kept, as in
  # Youtube::Http.
  class UploadClient
    UPLOAD_TIMEOUT_SECONDS = 30 * 60

    # Starts a resumable upload of a video with this metadata; returns the session URL to send it to.
    def start(url, access_token:, metadata:, size:, content_type:)
      uri = URI(url)
      request = Net::HTTP::Post.new(uri, "Authorization" => "Bearer #{access_token}", "Content-Type" => "application/json; charset=UTF-8",
                                         "X-Upload-Content-Length" => size.to_s, "X-Upload-Content-Type" => content_type)
      request.body = metadata.to_json
      response = perform(uri, request)
      response["Location"].presence || raise(Error, "Google didn't start the upload.")
    end

    # Sends the whole file to the session; returns the created video's resource.
    def send_file(session_url, io, size:, content_type:)
      uri = URI(session_url)
      request = Net::HTTP::Put.new(uri, "Content-Type" => content_type, "Content-Length" => size.to_s)
      request.body_stream = io
      parse(perform(uri, request, read_timeout: UPLOAD_TIMEOUT_SECONDS))
    end

    def post_image(url, access_token:, image:, content_type:)
      uri = URI(url)
      request = Net::HTTP::Post.new(uri, "Authorization" => "Bearer #{access_token}", "Content-Type" => content_type)
      request.body = image
      parse(perform(uri, request))
    end

    private
      def perform(uri, request, read_timeout: 60)
        response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: read_timeout,
                                   write_timeout: UPLOAD_TIMEOUT_SECONDS) { |http| http.request(request) }
        raise Error, "Google refused the upload: #{Http.message(parse(response), response)}" unless response.is_a?(Net::HTTPSuccess)

        response
      rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout => e
        raise Error, "Google could not be reached: #{e.message}"
      end

      def parse(response)
        response.body.present? ? JSON.parse(response.body) : {}
      rescue JSON::ParserError
        {}
      end
  end
end
