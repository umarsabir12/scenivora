module Youtube
  # Uploads a rendered project to a connected channel (YouTube Data API videos.insert, as a resumable
  # upload), then sets its thumbnail. Never public: always private, or scheduled (private with a
  # publish time). Not made for kids. containsSyntheticMedia is YouTube's "altered or synthetic
  # content" answer, which the user picks. Captions aren't sent: they need a wider login
  # (youtube.force-ssl) than the channel was connected with.
  #
  # From the API docs, read 2026-11-24: 100 uploads a day (1 unit each, in their own quota bucket);
  # a thumbnail is about 50 units of the 10,000 a day; youtube.upload covers both; uploads from
  # unverified API projects are not restricted to private.
  class Uploader
    UPLOAD_URL = "https://www.googleapis.com/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status".freeze
    THUMBNAIL_URL = "https://www.googleapis.com/upload/youtube/v3/thumbnails/set".freeze
    # YouTube's own category ids for Ai::MetadataGenerator::CATEGORIES.
    CATEGORY_IDS = {
      "Film & Animation" => "1", "Autos & Vehicles" => "2", "Music" => "10", "Pets & Animals" => "15", "Sports" => "17",
      "Travel & Events" => "19", "Gaming" => "20", "People & Blogs" => "22", "Comedy" => "23", "Entertainment" => "24",
      "News & Politics" => "25", "Howto & Style" => "26", "Education" => "27", "Science & Technology" => "28",
      "Nonprofits & Activism" => "29"
    }.freeze
    MAX_TITLE = 100
    # YouTube allows 500 characters of tags in all.
    MAX_TAGS_TOTAL = 500

    # thumbnail: nil, or why it wasn't set (it's never worth failing the upload for).
    Result = Data.define(:video_id, :thumbnail)

    def initialize(oauth: Oauth.new, client: UploadClient.new)
      @oauth = oauth
      @client = client
    end

    # publish_at: nil for private, or a future Time for a scheduled video.
    def call(channel:, project:, publish_at: nil, synthetic: false)
      token = @oauth.refresh(channel.refresh_token).access_token
      video = project.video
      session = @client.start(UPLOAD_URL, access_token: token, metadata: metadata(project, publish_at, synthetic),
                                          size: video.byte_size, content_type: video.content_type.presence || "video/mp4")
      created = video.open { |file| @client.send_file(session, file, size: video.byte_size, content_type: video.content_type.presence || "video/mp4") }
      video_id = created["id"].presence || raise(Error, "YouTube didn't return the new video's id.")
      Result.new(video_id: video_id, thumbnail: set_thumbnail(project, video_id, token))
    end

    def metadata(project, publish_at, synthetic)
      snippet = { title: (project.yt_title.presence || project.title).first(MAX_TITLE), description: project.yt_description.to_s,
                  tags: clean_tags(project.yt_tags), categoryId: CATEGORY_IDS.fetch(project.yt_category.to_s, CATEGORY_IDS["Education"]) }
      status = { privacyStatus: "private", selfDeclaredMadeForKids: false, containsSyntheticMedia: synthetic == true }
      status[:publishAt] = publish_at.utc.iso8601 if publish_at
      { snippet: snippet, status: status }
    end

    private
      # No angle brackets and MAX_TAGS_TOTAL characters in all, or YouTube refuses the whole upload.
      def clean_tags(tags)
        total = 0
        Array(tags).map { |tag| tag.to_s.delete("<>").squish }.reject(&:empty?).uniq
                   .take_while { |tag| (total += tag.length) <= MAX_TAGS_TOTAL }
      end

      # The AI thumbnail, else the frame from the render. A Short's thumbnail can only be set once
      # YouTube has processed it, so it's left to YouTube.
      def set_thumbnail(project, video_id, token)
        return "A Short's thumbnail is chosen in YouTube." if project.short?

        image = project.ai_thumbnail_image.attached? ? project.ai_thumbnail_image : project.thumbnail
        return "There was no thumbnail to send." unless image.attached?

        @client.post_image("#{THUMBNAIL_URL}?videoId=#{video_id}", access_token: token, image: image.download,
                                                                   content_type: image.content_type.presence || "image/jpeg")
        nil
      rescue Error => e
        "The thumbnail wasn't set: #{e.message}"
      end
  end
end
