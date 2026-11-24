require "test_helper"

class Youtube::OauthTest < ActiveSupport::TestCase
  # Answers Google's endpoints from a hash of url => response, and records every request.
  class FakeHttp
    attr_reader :requests

    def initialize(responses)
      @responses = responses
      @requests = []
    end

    def post(url, form)
      @requests << [ :post, url, form ]
      @responses.fetch(url)
    end

    def get(url, params, access_token:)
      @requests << [ :get, url, params, access_token ]
      @responses.fetch(url)
    end
  end

  def oauth(http = FakeHttp.new({}))
    Youtube::Oauth.new(client_id: "client-1", client_secret: "secret-1", http: http)
  end

  test "the consent link asks for a lasting login, the upload scope and an account choice" do
    url = oauth.authorize_url(redirect_uri: "http://localhost:3000/youtube/callback", state: "abc")
    query = Rack::Utils.parse_query(URI(url).query)

    assert url.start_with?(Youtube::Oauth::AUTHORIZE_URL)
    assert_equal "client-1", query["client_id"]
    assert_equal "http://localhost:3000/youtube/callback", query["redirect_uri"]
    assert_equal "offline", query["access_type"]
    assert_equal "consent select_account", query["prompt"]
    assert_equal "abc", query["state"]
    assert_includes query["scope"].split, "https://www.googleapis.com/auth/youtube.upload"
  end

  test "exchanges the code for tokens and lists the channels the login reaches" do
    http = FakeHttp.new(
      Youtube::Oauth::TOKEN_URL => { "access_token" => "at-1", "refresh_token" => "rt-1", "expires_in" => 3599, "scope" => "s1 s2" },
      Youtube::Oauth::CHANNELS_URL => { "items" => [ { "id" => "UC123", "snippet" => { "title" => "Great Men Stories",
                                                                                     "thumbnails" => { "default" => { "url" => "https://yt3/x.jpg" } } } } ] })

    tokens = oauth(http).exchange(code: "code-1", redirect_uri: "http://localhost:3000/youtube/callback")
    channels = oauth(http).channels(tokens.access_token)

    assert_equal [ "at-1", "rt-1", "s1 s2" ], [ tokens.access_token, tokens.refresh_token, tokens.scopes ]
    assert_in_delta Time.current + 3599, tokens.expires_at, 5
    _, _, form = http.requests.first
    assert_equal({ code: "code-1", redirect_uri: "http://localhost:3000/youtube/callback", grant_type: "authorization_code",
                   client_id: "client-1", client_secret: "secret-1" }, form)
    assert_equal [ Youtube::Oauth::Channel.new(id: "UC123", title: "Great Men Stories", thumbnail_url: "https://yt3/x.jpg") ], channels
    assert_equal [ :get, Youtube::Oauth::CHANNELS_URL, { part: "snippet", mine: "true" }, "at-1" ], http.requests.last
  end

  test "is configured only with both the client id and secret" do
    assert oauth.configured?
    assert_not Youtube::Oauth.new(client_id: "client-1", client_secret: nil).configured?
  end
end
