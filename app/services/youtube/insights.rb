module Youtube
  # A connected channel's numbers for its page: lifetime totals and recent uploads (YouTube Data API),
  # and, for the last `days` days, views, watch time, Shorts against long videos, where views come
  # from, top videos and the audience (YouTube Analytics API). The youtube.readonly login reads both.
  # YouTube's analytics arrive two to three days late, and impressions and click-through rate aren't
  # in its API at all, only in YouTube Studio.
  class Insights
    DATA_URL = "https://www.googleapis.com/youtube/v3".freeze
    ANALYTICS_URL = "https://youtubeanalytics.googleapis.com/v2/reports".freeze
    RANGES = [ 7, 28, 90, 365 ].freeze
    RECENT_VIDEOS = 25
    # Since October 2024 a Short can be up to three minutes.
    SHORT_SECONDS = 180
    CACHE_FOR = 1.hour

    Report = Data.define(:days, :lifetime, :totals, :daily, :formats, :traffic, :videos, :top_videos, :countries, :ages,
                         :genders, :fetched_at)
    Video = Data.define(:id, :title, :thumbnail_url, :published_at, :seconds, :privacy, :views, :likes, :comments, :period) do
      def short? = seconds.positive? && seconds <= SHORT_SECONDS
      def url = "https://www.youtube.com/watch?v=#{id}"
    end

    # Plain names for YouTube's traffic source codes; unknown codes are humanized.
    TRAFFIC_NAMES = {
      "SHORTS" => "Shorts feed", "YT_SEARCH" => "YouTube search", "SUBSCRIBER" => "Browse and home",
      "RELATED_VIDEO" => "Suggested videos", "YT_CHANNEL" => "Channel page", "YT_OTHER_PAGE" => "Other YouTube pages",
      "EXT_URL" => "Other websites", "NO_LINK_OTHER" => "Direct or unknown", "NO_LINK_EMBEDDED" => "Embedded players",
      "PLAYLIST" => "Playlists", "YT_PLAYLIST_PAGE" => "Playlist pages", "NOTIFICATION" => "Notifications",
      "END_SCREEN" => "End screens", "HASHTAGS" => "Hashtag pages", "SOUND_PAGE" => "Sound pages",
      "SHORTS_CONTENT_LINKS" => "Links in Shorts", "VIDEO_REMIXES" => "Remixes", "ADVERTISING" => "Ads",
      "CAMPAIGN_CARD" => "Campaign cards", "ANNOTATION" => "Cards and annotations", "PRODUCT_PAGE" => "Product pages"
    }.freeze

    def initialize(oauth: Oauth.new, http: Http, cache: Rails.cache)
      @oauth = oauth
      @http = http
      @cache = cache
    end

    def call(channel, days: 28)
      days = RANGES.include?(days) ? days : 28
      @cache.fetch([ "youtube_insights", channel.id, channel.updated_at.to_i, days ], expires_in: CACHE_FOR) do
        build(channel, days)
      end
    end

    private
      def build(channel, days)
        @token = @oauth.refresh(channel.refresh_token).access_token
        @range = { ids: "channel==MINE", startDate: (Date.current - days).iso8601, endDate: Date.current.iso8601 }

        item = Array(data("channels", part: "statistics,contentDetails", id: channel.channel_id)["items"]).first || {}
        stats = item["statistics"] || {}
        lifetime = { subscribers: stats["subscriberCount"].to_i, views: stats["viewCount"].to_i, videos: stats["videoCount"].to_i }

        per_video = report(metrics: "views,estimatedMinutesWatched,averageViewPercentage,subscribersGained", dimensions: "video",
                           sort: "-views", maxResults: 200).index_by { |row| row["video"] }
        recent = recent_video_ids(item.dig("contentDetails", "relatedPlaylists", "uploads"))
        top_ids = per_video.keys.first(10)
        videos = videos(recent | top_ids, per_video).index_by(&:id)

        Report.new(days: days, lifetime: lifetime, totals: totals, daily: daily(days), formats: formats, traffic: traffic,
                   videos: recent.filter_map { |id| videos[id] }, top_videos: top_ids.filter_map { |id| videos[id] },
                   countries: report(metrics: "views", dimensions: "country", sort: "-views", maxResults: 8).map { |row| [ row["country"], row["views"] ] },
                   ages: audience("ageGroup"), genders: audience("gender"), fetched_at: Time.current)
      end

      def totals
        row = report(metrics: "views,estimatedMinutesWatched,averageViewDuration,averageViewPercentage,subscribersGained," \
                              "subscribersLost,likes,comments,shares").first || {}
        row.transform_keys(&:underscore).transform_keys(&:to_sym).transform_values(&:to_f)
      end

      # One row per day up to YouTube's latest day, with the days it skipped filled in as zero.
      def daily(days)
        rows = report(metrics: "views", dimensions: "day", sort: "day").index_by { |row| row["day"] }
        last = rows.keys.max&.to_date or return []
        ((Date.current - days)..last).map { |day| [ day, rows.dig(day.iso8601, "views").to_i ] }
      end

      # "shorts" and "videoOnDemand" (long videos), each with views, watch minutes and % watched.
      def formats
        report(metrics: "views,estimatedMinutesWatched,averageViewPercentage", dimensions: "creatorContentType")
          .index_by { |row| row["creatorContentType"] }
      end

      def traffic
        report(metrics: "views", dimensions: "insightTrafficSourceType", sort: "-views").map do |row|
          code = row["insightTrafficSourceType"]
          [ TRAFFIC_NAMES.fetch(code) { code.to_s.humanize }, row["views"] ]
        end
      end

      # viewerPercentage by age group or gender, summed over the other one.
      def audience(dimension)
        @audience ||= report(metrics: "viewerPercentage", dimensions: "ageGroup,gender")
        @audience.group_by { |row| row[dimension] }
          .map { |key, rows| [ key.to_s.delete_prefix("age"), rows.sum { |row| row["viewerPercentage"] }.round(1) ] }
          .sort_by { |key, _| key }
      end

      def recent_video_ids(uploads)
        return [] if uploads.blank?

        Array(data("playlistItems", part: "contentDetails", playlistId: uploads, maxResults: RECENT_VIDEOS)["items"])
          .filter_map { |item| item.dig("contentDetails", "videoId") }
      end

      def videos(ids, per_video)
        ids.each_slice(50).flat_map do |slice|
          Array(data("videos", part: "snippet,statistics,contentDetails,status", id: slice.join(","))["items"]).map do |item|
            stats = item["statistics"] || {}
            Video.new(id: item["id"], title: item.dig("snippet", "title"), thumbnail_url: item.dig("snippet", "thumbnails", "medium", "url"),
                      published_at: item.dig("snippet", "publishedAt")&.to_time, seconds: seconds(item.dig("contentDetails", "duration")),
                      privacy: item.dig("status", "privacyStatus"), views: stats["viewCount"].to_i, likes: stats["likeCount"].to_i,
                      comments: stats["commentCount"].to_i, period: per_video[item["id"]])
          end
        end
      end

      def seconds(iso)
        ActiveSupport::Duration.parse(iso.to_s).to_i
      rescue ActiveSupport::Duration::ISO8601Parser::ParsingError
        0
      end

      def data(resource, params)
        @http.get("#{DATA_URL}/#{resource}", params, access_token: @token)
      end

      # Rows as hashes keyed by column name.
      def report(params)
        result = @http.get(ANALYTICS_URL, @range.merge(params), access_token: @token)
        headers = Array(result["columnHeaders"]).map { |header| header["name"] }
        Array(result["rows"]).map { |row| headers.zip(row).to_h }
      end
  end
end
