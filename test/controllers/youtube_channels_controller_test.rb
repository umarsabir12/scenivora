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

  test "a channel's insights page shows the period's numbers, and another user's channel is not found" do
    channel = @user.youtube_channels.create!(channel_id: "UC123", title: "Great Men Stories", refresh_token: "rt-1")
    video = Youtube::Insights::Video.new(id: "v1", title: "Stallone Had $106", thumbnail_url: nil, published_at: 2.days.ago, seconds: 53,
                                         privacy: "public", views: 1240, likes: 18, comments: 1, period: { "views" => 900, "averageViewPercentage" => 68.7, "subscribersGained" => 2 })
    report = Youtube::Insights::Report.new(days: 7, lifetime: { subscribers: 2320, views: 45535, videos: 75 },
                                           totals: { views: 4768.0, estimated_minutes_watched: 1571.0, average_view_duration: 39.0, average_view_percentage: 45.7,
                                                     subscribers_gained: 17.0, subscribers_lost: 11.0 },
                                           daily: [ [ Date.current - 4, 20 ], [ Date.current - 3, 7 ] ],
                                           formats: { "shorts" => { "views" => 4551, "estimatedMinutesWatched" => 1309, "averageViewPercentage" => 75.2 } },
                                           traffic: [ [ "Shorts feed", 4156 ] ], videos: [ video ], top_videos: [ video ], countries: [ [ "GB", 442 ] ],
                                           ages: [ [ "35-44", 24.0 ] ], genders: [ [ "male", 71.1 ] ], fetched_at: Time.current)
    insights = Object.new
    insights.define_singleton_method(:call) { |_channel, days:| report.with(days: days) }

    with_stubbed_new(Youtube::Insights, insights) do
      get youtube_channel_url(channel, days: 7)
    end

    assert_response :success
    assert_select "[data-testid=insights-lifetime]", text: /Subscribers\s+2,320/
    assert_select "[data-testid=insights-totals]", text: /Views\s+4,768.*Subscribers\s+\+6/m
    assert_select "[data-testid=insights-daily] > div", 2
    assert_select "[data-testid=insights-traffic] li", text: /Shorts feed\s+4,156 · 100%/
    assert_select "[data-testid=insights-videos] tr", text: /Stallone Had \$106.*Short · 0:53.*900.*69%/m
    assert_select "[data-testid=insights-countries] li", text: /United Kingdom/
    assert_select "nav[aria-label=Period] a[aria-current=page]", text: "7 days"

    other = users(:two).youtube_channels.create!(channel_id: "UC9", title: "Theirs", refresh_token: "rt-9")
    get youtube_channel_url(other)
    assert_response :not_found
  end

  test "the insights page says so when Google refuses" do
    channel = @user.youtube_channels.create!(channel_id: "UC123", title: "Great Men Stories", refresh_token: "rt-1")
    insights = Object.new
    insights.define_singleton_method(:call) { |*, **| raise Youtube::Error, "Google refused the request: invalid_grant" }

    with_stubbed_new(Youtube::Insights, insights) do
      get youtube_channel_url(channel)
    end

    assert_response :success
    assert_select "[data-testid=insights-error]", text: /invalid_grant/
  end
end
