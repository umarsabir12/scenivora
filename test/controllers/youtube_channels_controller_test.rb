require "test_helper"

class YoutubeChannelsControllerTest < ActionDispatch::IntegrationTest
  # Stands in for Google: returns the given channels for any code, and records revokes.
  class FakeOauth
    attr_reader :revoked

    def initialize(channels: [], refresh_token: "rt-1", configured: true)
      @channels = channels
      @refresh_token = refresh_token
      @configured = configured
      @revoked = []
    end

    def configured? = @configured
    def authorize_url(redirect_uri:, state:) = "https://accounts.google.com/o/oauth2/v2/auth?state=#{state}&redirect_uri=#{redirect_uri}"
    def exchange(code:, redirect_uri:) = Youtube::Oauth::Tokens.new(access_token: "at-1", refresh_token: @refresh_token, expires_at: 1.hour.from_now, scopes: "s1")
    def channels(_access_token) = @channels
    def revoke(token) = @revoked << token
  end

  setup do
    @user = users(:one)
    sign_in @user
    @channel = Youtube::Oauth::Channel.new(id: "UC123", title: "Great Men Stories", thumbnail_url: nil)
  end

  # Goes to Google and comes back with Google's state, like a browser would.
  def connect_through_google
    post connect_youtube_channels_url
    state = Rack::Utils.parse_query(URI(response.location).query)["state"]
    get youtube_callback_url(code: "code-1", state: state)
  end

  test "connecting sends the user to Google, and Google's answer saves the channel with an encrypted login" do
    with_stubbed_new(Youtube::Oauth, FakeOauth.new(channels: [ @channel ])) do
      connect_through_google
    end

    assert_redirected_to youtube_channels_url
    assert_equal "Connected Great Men Stories.", flash[:notice]
    channel = @user.youtube_channels.sole
    assert_equal [ "UC123", "rt-1" ], [ channel.channel_id, channel.refresh_token ]
    assert_not_includes YoutubeChannel.connection.select_value("SELECT refresh_token FROM youtube_channels"), "rt-1"
  end

  test "connecting the same channel again updates it instead of adding a second one" do
    @user.youtube_channels.create!(channel_id: "UC123", title: "Old name", refresh_token: "rt-old")

    with_stubbed_new(Youtube::Oauth, FakeOauth.new(channels: [ @channel ], refresh_token: "rt-new")) do
      connect_through_google
    end

    assert_equal [ [ "Great Men Stories", "rt-new" ] ], @user.youtube_channels.map { |c| [ c.title, c.refresh_token ] }
  end

  test "an answer with the wrong state, or a cancelled consent, saves nothing" do
    with_stubbed_new(Youtube::Oauth, FakeOauth.new(channels: [ @channel ])) do
      post connect_youtube_channels_url
      get youtube_callback_url(code: "code-1", state: "forged")
      assert_equal "That sign-in link expired. Please connect again.", flash[:alert]

      post connect_youtube_channels_url
      get youtube_callback_url(error: "access_denied")
      assert_equal "Connecting was cancelled.", flash[:alert]
    end

    assert_empty @user.youtube_channels
  end

  test "a login without a refresh token is not saved" do
    with_stubbed_new(Youtube::Oauth, FakeOauth.new(channels: [ @channel ], refresh_token: nil)) do
      connect_through_google
    end

    assert_match "lasting login", flash[:alert]
    assert_empty @user.youtube_channels
  end

  test "lists connected channels, and disconnecting revokes the login at Google" do
    channel = @user.youtube_channels.create!(channel_id: "UC123", title: "Great Men Stories", refresh_token: "rt-1")
    fake = FakeOauth.new

    with_stubbed_new(Youtube::Oauth, fake) do
      get youtube_channels_url
      assert_select "[data-testid=youtube-channels] li", text: /Great Men Stories/

      delete youtube_channel_url(channel)
    end

    assert_redirected_to youtube_channels_url
    assert_equal [ "rt-1" ], fake.revoked
    assert_empty @user.youtube_channels.reload
  end

  test "can't disconnect another user's channel" do
    other = users(:two).youtube_channels.create!(channel_id: "UC999", title: "Theirs", refresh_token: "rt-9")

    with_stubbed_new(Youtube::Oauth, FakeOauth.new) do
      delete youtube_channel_url(other)
    end

    assert_response :not_found
    assert YoutubeChannel.exists?(other.id)
  end
end
