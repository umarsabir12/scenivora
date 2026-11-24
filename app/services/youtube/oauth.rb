module Youtube
  # Google sign-in for YouTube channels (OAuth 2.0 for web servers): the consent link, the code
  # exchange, access-token refresh, the channels a login reaches, and revoking a login.
  # Needs GOOGLE_OAUTH_CLIENT_ID and GOOGLE_OAUTH_CLIENT_SECRET.
  class Oauth
    AUTHORIZE_URL = "https://accounts.google.com/o/oauth2/v2/auth".freeze
    TOKEN_URL = "https://oauth2.googleapis.com/token".freeze
    REVOKE_URL = "https://oauth2.googleapis.com/revoke".freeze
    CHANNELS_URL = "https://www.googleapis.com/youtube/v3/channels".freeze
    # Upload videos and thumbnails, and read the channel.
    SCOPES = %w[https://www.googleapis.com/auth/youtube.upload https://www.googleapis.com/auth/youtube.readonly].freeze

    Tokens = Data.define(:access_token, :refresh_token, :expires_at, :scopes)
    Channel = Data.define(:id, :title, :thumbnail_url)

    def initialize(client_id: ENV["GOOGLE_OAUTH_CLIENT_ID"], client_secret: ENV["GOOGLE_OAUTH_CLIENT_SECRET"], http: Http)
      @client_id = client_id
      @client_secret = client_secret
      @http = http
    end

    def configured?
      @client_id.present? && @client_secret.present?
    end

    # Google's consent page. "consent" makes Google send a refresh token every time, and
    # "select_account" lets the user pick which account or brand channel to connect.
    def authorize_url(redirect_uri:, state:)
      query = { client_id: @client_id, redirect_uri: redirect_uri, response_type: "code", scope: SCOPES.join(" "),
                access_type: "offline", prompt: "consent select_account", include_granted_scopes: "true", state: state }
      "#{AUTHORIZE_URL}?#{URI.encode_www_form(query)}"
    end

    def exchange(code:, redirect_uri:)
      tokens(@http.post(TOKEN_URL, code: code, redirect_uri: redirect_uri, grant_type: "authorization_code", **client))
    end

    # A fresh access token for a saved login. Google doesn't send a new refresh token here.
    def refresh(refresh_token)
      tokens(@http.post(TOKEN_URL, refresh_token: refresh_token, grant_type: "refresh_token", **client))
    end

    def channels(access_token)
      data = @http.get(CHANNELS_URL, { part: "snippet", mine: "true" }, access_token: access_token)
      Array(data["items"]).map do |item|
        snippet = item["snippet"] || {}
        Channel.new(id: item["id"], title: snippet["title"].presence || item["id"],
                    thumbnail_url: snippet.dig("thumbnails", "default", "url"))
      end
    end

    def revoke(token)
      @http.post(REVOKE_URL, token: token)
    end

    private
      def client
        { client_id: @client_id, client_secret: @client_secret }
      end

      def tokens(data)
        Tokens.new(access_token: data["access_token"], refresh_token: data["refresh_token"],
                   expires_at: Time.current + data["expires_in"].to_i.seconds, scopes: data["scope"].to_s)
      end
  end
end
