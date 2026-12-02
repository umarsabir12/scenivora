require "test_helper"

class Youtube::UploaderTest < ActiveSupport::TestCase
  class FakeOauth
    def refresh(_token) = Youtube::Oauth::Tokens.new(access_token: "at", refresh_token: nil, expires_at: 1.hour.from_now, scopes: "")
  end

  class FakeClient
    attr_reader :metadata, :sent, :images

    def initialize(thumbnail_error: nil)
      @thumbnail_error = thumbnail_error
      @images = []
    end

    def start(url, access_token:, metadata:, size:, content_type:)
      @metadata = metadata
      "https://upload.example/session"
    end

    def send_file(session_url, io, size:, content_type:)
      @sent = [ session_url, io.read, size, content_type ]
      { "id" => "vid123" }
    end

    def post_image(url, access_token:, image:, content_type:)
      raise Youtube::Error, @thumbnail_error if @thumbnail_error

      @images << [ url, image, content_type ]
      {}
    end
  end

  setup do
    @project = project_with_approved_scenes(status: "rendered")
    attach_rendered_video(@project)
    @project.update!(yt_title: "Why the Sea Rises", yt_description: "A hook about tides.", yt_tags: %w[tides moon],
                     yt_category: "Science & Technology")
    @channel = users(:one).youtube_channels.create!(channel_id: "UC1", title: "Great Men Stories", refresh_token: "rt")
  end

  def upload(client = FakeClient.new, **options)
    result = Youtube::Uploader.new(oauth: FakeOauth.new, client: client).call(channel: @channel, project: @project, **options)
    [ result, client ]
  end

  test "uploads the video as private with its details, not made for kids, and sets the thumbnail" do
    result, client = upload

    assert_equal "vid123", result.video_id
    assert_nil result.thumbnail
    assert_equal({ title: "Why the Sea Rises", description: "A hook about tides.", tags: %w[tides moon], categoryId: "28" }, client.metadata[:snippet])
    assert_equal({ privacyStatus: "private", selfDeclaredMadeForKids: false, containsSyntheticMedia: false }, client.metadata[:status])
    assert_equal [ "https://upload.example/session", "mp4", 3, "video/mp4" ], client.sent
    assert_equal "#{Youtube::Uploader::THUMBNAIL_URL}?videoId=vid123", client.images.sole.first
  end

  test "tags are cleaned before upload: no angle brackets, 500 characters in all" do
    @project.update_columns(yt_tags: [ "tides <b>", "moon>", "" ] + Array.new(30) { |n| "ocean science #{n}" })
    _, client = upload

    tags = client.metadata[:snippet][:tags]
    assert_equal [ "tides b", "moon" ], tags.first(2)
    assert tags.none? { |tag| tag.match?(/[<>]/) || tag.blank? }
    assert_operator tags.sum(&:length), :<=, Youtube::Uploader::MAX_TAGS_TOTAL
  end

  test "a scheduled upload stays private with a publish time, and the synthetic answer is passed on" do
    _result, client = upload(publish_at: Time.utc(2026, 12, 1, 15, 30), synthetic: true)

    assert_equal "private", client.metadata[:status][:privacyStatus]
    assert_equal "2026-12-01T15:30:00Z", client.metadata[:status][:publishAt]
    assert client.metadata[:status][:containsSyntheticMedia]
  end

  test "a failed thumbnail doesn't fail the upload, and a Short's thumbnail is left to YouTube" do
    result, = upload(FakeClient.new(thumbnail_error: "Google refused the upload: forbidden"))
    assert_equal "vid123", result.video_id
    assert_match "The thumbnail wasn't set", result.thumbnail

    @project.update!(video_format: "short")
    result, client = upload
    assert_empty client.images
    assert_match "Short", result.thumbnail
  end
end
