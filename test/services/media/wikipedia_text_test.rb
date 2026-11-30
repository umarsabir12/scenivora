require "test_helper"

class Media::WikipediaTextTest < ActiveSupport::TestCase
  class FakeHttp
    attr_reader :requests

    def initialize(pages)
      @pages = pages
      @requests = []
    end

    def get(_url, params)
      @requests << params
      page = @pages.fetch(params[:titles])
      raise page if page.is_a?(Exception)

      { "query" => { "pages" => [ page ] } }
    end
  end

  test "fetches each article's plain text, cut to the limit, and leaves out missing or unreachable ones" do
    http = FakeHttp.new({
      "Henry Tandey" => { "title" => "Henry Tandey", "extract" => "Born 1891. " + ("x" * Media::WikipediaText::MAX_CHARS) },
      "Made Up" => { "title" => "Made Up", "missing" => true },
      "Marcoing" => Media::Error.new("en.wikipedia.org responded with 503")
    })

    texts = Media::WikipediaText.new(http: http).fetch([ "Henry Tandey", "Made Up", "Marcoing", "Henry Tandey", "" ])

    assert_equal [ "Henry Tandey" ], texts.keys
    assert_equal Media::WikipediaText::MAX_CHARS, texts["Henry Tandey"].length
    assert texts["Henry Tandey"].start_with?("Born 1891.")
    assert_equal 3, http.requests.size
    assert_equal 1, http.requests.first[:explaintext]
    assert_equal 1, http.requests.first[:redirects]
  end
end
