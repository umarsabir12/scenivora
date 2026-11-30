module Media
  # The plain text of English Wikipedia articles, so research facts can be checked against what the
  # article really says. Free: one request per article (full-text extracts come one page at a time).
  class WikipediaText
    ENDPOINT = CommonsSearch::METADATA_ENDPOINT
    # About 10k tokens per article. Long articles (Adolf Hitler) are cut, so their late sections
    # can't confirm a fact; such a fact needs other sources instead.
    MAX_CHARS = 40_000

    def initialize(http: HttpJson)
      @http = http
    end

    # Returns { title => the article's text } for the articles that exist. An article that can't be
    # fetched is left out.
    def fetch(titles)
      Array(titles).map { |title| title.to_s.squish }.reject(&:empty?).uniq.each_with_object({}) do |title, texts|
        page = Array(@http.get(ENDPOINT, action: "query", prop: "extracts", explaintext: 1, titles: title, redirects: 1,
                                         format: "json", formatversion: 2).dig("query", "pages")).first
        text = page && !page["missing"] && page["extract"].to_s.strip
        texts[title] = text.first(MAX_CHARS) if text.present?
      rescue Media::Error => e
        Rails.logger.warn("Could not fetch the Wikipedia article #{title}: #{e.message}")
      end
    end
  end
end
