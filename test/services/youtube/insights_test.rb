require "test_helper"

class Youtube::InsightsTest < ActiveSupport::TestCase
  # Answers the Data API by resource and the Analytics API by dimension, and records the queries.
  class FakeHttp
    attr_reader :queries

    def initialize = @queries = []

    def get(url, params, access_token:)
      @queries << [ url.split("/").last, params ]
      raise "wrong token" unless access_token == "at-1"

      case url.split("/").last
      when "channels" then { "items" => [ { "statistics" => { "subscriberCount" => "2320", "viewCount" => "45535", "videoCount" => "75" },
                                            "contentDetails" => { "relatedPlaylists" => { "uploads" => "UU1" } } } ] }
      when "playlistItems" then { "items" => [ { "contentDetails" => { "videoId" => "v1" } }, { "contentDetails" => { "videoId" => "v2" } } ] }
      when "videos" then { "items" => params[:id].split(",").map { |id| video(id) } }
      when "reports" then report(params)
      end
    end

    def video(id)
      { "id" => id, "snippet" => { "title" => "Video #{id}", "publishedAt" => "2026-11-10T10:00:00Z", "thumbnails" => { "medium" => { "url" => "https://i/#{id}.jpg" } } },
        "contentDetails" => { "duration" => id == "v1" ? "PT53S" : "PT5M11S" }, "status" => { "privacyStatus" => "public" },
        "statistics" => { "viewCount" => "1240", "likeCount" => "18", "commentCount" => "1" } }
    end

    def report(params)
      columns, rows =
        case params[:dimensions]
        when nil then [ %w[views estimatedMinutesWatched averageViewDuration averageViewPercentage subscribersGained subscribersLost likes comments shares],
                        [ [ 4768, 1571, 39, 45.75, 17, 11, 151, 4, 8 ] ] ]
        when "video" then [ %w[video views estimatedMinutesWatched averageViewPercentage subscribersGained], [ [ "v9", 1508, 544, 90.7, 4 ], [ "v1", 1240, 414, 68.7, 2 ] ] ]
        when "day" then [ %w[day views], [ [ (Date.current - 5).iso8601, 20 ], [ (Date.current - 3).iso8601, 7 ] ] ]
        when "creatorContentType" then [ %w[creatorContentType views estimatedMinutesWatched averageViewPercentage], [ [ "shorts", 4551, 1309, 75.2 ] ] ]
        when "insightTrafficSourceType" then [ %w[insightTrafficSourceType views], [ [ "SHORTS", 4156 ], [ "NEW_THING", 3 ] ] ]
        when "country" then [ %w[country views], [ [ "US", 730 ] ] ]
        when "ageGroup,gender" then [ %w[ageGroup gender viewerPercentage], [ [ "age35-44", "male", 17.2 ], [ "age35-44", "female", 6.8 ], [ "age65-", "male", 12.7 ] ] ]
        end
      { "columnHeaders" => columns.map { |name| { "name" => name } }, "rows" => rows }
    end
  end

  class FakeOauth
    def refresh(token) = Youtube::Oauth::Tokens.new(access_token: (token == "rt-1" ? "at-1" : "bad"), refresh_token: nil, expires_at: 1.hour.from_now, scopes: "")
  end

  setup do
    @channel = users(:one).youtube_channels.create!(channel_id: "UC1", title: "Great Men Stories", refresh_token: "rt-1")
    @http = FakeHttp.new
  end

  def insights(cache: ActiveSupport::Cache::NullStore.new)
    Youtube::Insights.new(oauth: FakeOauth.new, http: @http, cache: cache)
  end

  test "builds the report from the Data and Analytics APIs with a refreshed login" do
    report = insights.call(@channel, days: 7)

    assert_equal 7, report.days
    assert_equal({ subscribers: 2320, views: 45535, videos: 75 }, report.lifetime)
    assert_equal 4768.0, report.totals[:views]
    assert_equal 11.0, report.totals[:subscribers_lost]
    assert_equal (Date.current - 7..Date.current - 3).count, report.daily.size
    assert_equal [ [ Date.current - 4, 0 ], [ Date.current - 3, 7 ] ], report.daily.last(2)
    assert_equal 4551, report.formats["shorts"]["views"]
    assert_equal [ [ "Shorts feed", 4156 ], [ "New thing", 3 ] ], report.traffic
    assert_equal [ [ "35-44", 24.0 ], [ "65-", 12.7 ] ], report.ages
    assert_equal [ [ "female", 6.8 ], [ "male", 29.9 ] ], report.genders

    assert_equal %w[v1 v2], report.videos.map(&:id)
    assert report.videos.first.short?
    assert_not report.videos.last.short?
    assert_equal 1240, report.videos.first.period["views"]
    assert_nil report.videos.last.period
    assert_equal %w[v9 v1], report.top_videos.map(&:id)

    reports = @http.queries.select { |name, _| name == "reports" }.map(&:last)
    assert reports.all? { |params| params[:ids] == "channel==MINE" && params[:startDate] == (Date.current - 7).iso8601 }
    assert_equal 1, reports.count { |params| params[:dimensions] == "ageGroup,gender" }
  end

  test "an unknown period falls back to 28 days, and the report is cached per channel and period" do
    cache = ActiveSupport::Cache::MemoryStore.new

    assert_equal 28, insights(cache: cache).call(@channel, days: 3).days
    calls = @http.queries.size
    insights(cache: cache).call(@channel, days: 28)

    assert_equal calls, @http.queries.size
  end
end
