module Ai
  # Looks at every picture and clip in a video's library before the script is written and says what
  # each one really shows, so the script and the shot list can be built from pictures that exist.
  # Commons titles and categories are often wrong or vague ("Real Madrid vs. Atlético 2013 Set B 19", a
  # whole tournament category that holds the referees); a look is what tells a celebration from a
  # crowd. Pictures go in batches of BATCH_SIZE small previews, each labelled with its id, THREADS
  # batches at a time. A clip is judged from its poster frame.
  class MediaCatalog
    # entries: [Entry]. failed: ids that couldn't be previewed or described.
    Result = Data.define(:entries, :failed, :total_tokens, :cost_usd)
    # item: the Media::ImageResult or Media::VideoResult. kind: one of KINDS. usable: false for logos,
    # text pages, watermarks and pictures off the topic.
    Entry = Data.define(:id, :item, :shows, :people, :year, :kind, :usable) do
      def video? = item.is_a?(Media::VideoResult)
    end

    PROVIDER = "openai".freeze
    DEFAULT_MODEL = "gpt-6-luna".freeze
    PRICING_PER_MILLION = Ai::PictureScout::PRICING_PER_MILLION
    BATCH_SIZE = 16
    # Project 56's 15 batches took 4 minutes at 4 at once.
    THREADS = 6
    # Wikimedia serves thumbnails in fixed steps; this one is enough for a low-detail look.
    THUMB_WIDTH = 330
    KINDS = %w[action celebration portrait group crowd stadium trophy place object document logo other].freeze
    # How much of a title's start must be in the one the model copied back, or the other way round
    # (letters and digits only, accents dropped): enough to tell neighbours apart, while a title copied
    # with its extension ("Fuertes.jpg") or without its accents ("Roderic") still counts.
    TITLE_CHECK = 16

    SYSTEM_PROMPT = <<~PROMPT.freeze
      You catalog the pictures a documentary video can use. You get the video's topic, then pictures
      labelled with an id, their file title and, when known, the date taken. A "video clip" is shown by
      one frame of it. For each picture say what a viewer actually sees, judged from the picture first
      and the title second.

      Return only JSON:
      {"pictures": [{"id": "<id>",
                     "title": "<the file title given with this id, copied exactly>",
                     "shows": "<what is visible, at most 20 words: who or what, doing what, where>",
                     "people": ["<names, only when the title or caption names them>"],
                     "year": "<year taken or shown, from the date or title, or null>",
                     "kind": "action" | "celebration" | "portrait" | "group" | "crowd" | "stadium" | "trophy" |
                             "place" | "object" | "document" | "logo" | "other",
                     "usable": <false when it is a logo, mostly text, watermarked, blurry, graphic,
                                or has nothing to do with the topic>}]}
      Describe every id you were given, in order, each from its own picture: the one right after its
      label. You cannot recognise people from their faces: name people only from the title or caption.
    PROMPT

    def initialize(previews: Media::PreviewFetcher.new, model: ENV.fetch("OPENAI_CATALOG_MODEL", DEFAULT_MODEL), client: nil, threads: THREADS)
      @previews = previews
      @model = model
      @client = client
      @threads = threads
    end

    # items: ImageResults and VideoResults. Ids are "m1", "m2", ... in the order given. A batch that
    # fails leaves its ids failed; the catalog fails only when every batch did.
    def call(topic:, items:)
      batches = items.each_with_index.map { |item, index| [ "m#{index + 1}", item ] }.each_slice(BATCH_SIZE).to_a
      outcomes = ConcurrentWork.map(batches, threads: @threads, stop_on: Ai::OutOfCredits) { |batch| catalog(topic, batch) }
      errors = outcomes.filter_map { |outcome| outcome&.error }
      errors.each { |error| Rails.logger.warn("Media catalog batch failed: #{error.class}: #{error.message}") }
      raise errors.find { |error| error.is_a?(Ai::OutOfCredits) } if errors.any?(Ai::OutOfCredits)
      raise errors.first if errors.any? && errors.size == batches.size

      done = outcomes.zip(batches).map { |outcome, batch| outcome&.value || { entries: [], failed: batch.map(&:first), usage: {} } }
      usage = done.map { |batch| batch[:usage] }
      Result.new(entries: done.flat_map { |batch| batch[:entries] }, failed: done.flat_map { |batch| batch[:failed] },
                 total_tokens: usage.sum { |tokens| tokens.fetch("total_tokens", 0) }, cost_usd: cost(usage))
    end

    # A Wikimedia file's small thumbnail, or the URL as it is for other sources. width: one of
    # Wikimedia's fixed steps (250, 330, 500, 960...).
    def self.thumb_url(url, width: THUMB_WIDTH)
      url = url.to_s.sub(/\?.*\z/, "")
      if url.include?("/commons/thumb/")
        url.sub(%r{/\d+px-([^/]+)\z}, "/#{width}px-\\1")
      elsif (match = url.match(%r{\Ahttps://upload\.wikimedia\.org/wikipedia/commons/(\h/\h\h)/([^/]+)\z}))
        name = match[2]
        name += ".jpg" if name.match?(/\.(tiff?|pdf)\z/i)
        name += ".png" if name.match?(/\.svg\z/i)
        "https://upload.wikimedia.org/wikipedia/commons/thumb/#{match[1]}/#{match[2]}/#{width}px-#{name}"
      else
        url
      end
    end

    # A file's title from its page address, without the extension: "Euro 2016 final 1".
    def self.title_of(item)
      CGI.unescape(item.page_url.to_s[/File:(.+)\z/, 1].to_s).tr("_", " ").sub(/\.\w+\z/, "")
    end

    private
      attr_reader :model

      def client
        @client ||= Ai::OpenaiClient.build
      end

      # One batch: { entries:, failed:, usage: }. A description whose copied title isn't its picture's
      # is dropped: the model sometimes moves a description onto the next picture (project 22 called
      # "Cristiano_Ronaldo_Portugal.jpg" a Manchester United photo and Madeira Airport Ronaldo at Juventus).
      def catalog(topic, batch)
        failed = []
        shown = batch.filter_map { |id, item| (jpeg = preview(item)) ? [ id, item, jpeg ] : (failed << id && nil) }
        return { entries: [], failed: failed, usage: {} } if shown.empty?

        described, usage = describe(topic, shown)
        entries = shown.filter_map do |id, item, _|
          data = described[id]
          unless data && same_title?(item, data["title"])
            Rails.logger.info("Media catalog dropped #{id} #{self.class.title_of(item).inspect}: " \
                              "#{data ? "described as #{data["title"].inspect}" : "not described"}")
            next failed << id && nil
          end

          entry(id, item, data)
        end
        { entries: entries, failed: failed, usage: usage }
      end

      def preview(item)
        url = item.is_a?(Media::VideoResult) ? item.poster_url : item.image_url
        return if url.blank?

        @previews.jpeg(Ai::PictureScout::Preview.new(url.hash.abs, self.class.thumb_url(url), nil))
      rescue Media::Error, Media::Ffmpeg::Error => e
        Rails.logger.warn("Media catalog could not preview #{url}: #{e.message}")
        nil
      end

      # [id => the model's hash for that picture, the call's usage].
      def describe(topic, shown)
        content = [ { type: "text", text: "Topic: #{topic}" } ] + shown.flat_map do |id, item, jpeg|
          [ { type: "text", text: label(id, item) },
            { type: "image_url", image_url: { url: "data:image/jpeg;base64,#{Base64.strict_encode64(jpeg)}", detail: "low" } } ]
        end
        parameters = { model: model, messages: [ { role: "system", content: SYSTEM_PROMPT }, { role: "user", content: content } ] }
        parameters[:reasoning_effort] = "low" if model.start_with?("gpt-5", "gpt-6", "o")
        response = client.chat(parameters: parameters)
        [ parse(response.dig("choices", 0, "message", "content")), response.fetch("usage", {}) ]
      rescue OpenAI::Error, Faraday::Error => e
        raise Ai::Error.from(e, "Media catalog failed")
      end

      def label(id, item)
        [ id, self.class.title_of(item).presence, ("video clip" if item.is_a?(Media::VideoResult)),
          (item.taken_on.presence && "taken #{item.taken_on}"), item.description.to_s.squish.first(100).presence ].compact.join(" | ")
      end

      # Whether the copied title holds the start of the picture's own, or the other way round. A
      # picture with no title has nothing to compare.
      def same_title?(item, copied)
        simple = ->(text) { text.to_s.unicode_normalize(:nfkd).gsub(/\p{Mn}/, "").downcase.gsub(/[^[:alnum:]]/, "") }
        own = simple.call(self.class.title_of(item))
        theirs = simple.call(copied)
        return true if own.empty?
        return false if theirs.empty?

        theirs.include?(own.first(TITLE_CHECK)) || own.include?(theirs.first(TITLE_CHECK))
      end

      def parse(text)
        data = JSON.parse(text.to_s[/\{.*\}/m].to_s) rescue {}
        Array(data.is_a?(Hash) ? data["pictures"] : nil).select { |picture| picture.is_a?(Hash) }.index_by { |picture| picture["id"].to_s }
      end

      def entry(id, item, data)
        Entry.new(id: id, item: item, shows: data["shows"].to_s.squish.first(200),
                  people: Array(data["people"]).map { |name| name.to_s.squish }.compact_blank.first(5),
                  year: data["year"].to_s[/\d{4}/], kind: data["kind"].presence_in(KINDS) || "other",
                  usable: data["usable"] != false)
      end

      def cost(usages)
        prices = PRICING_PER_MILLION.fetch(model, { input: 0, output: 0 })
        tokens = ->(key) { usages.sum { |usage| usage.fetch(key, 0) } }
        ((tokens.call("prompt_tokens") * prices[:input] + tokens.call("completion_tokens") * prices[:output]) / 1_000_000.0).to_d.round(6)
      end
  end
end
