require "test_helper"

class PictureCatalogTest < ActiveSupport::TestCase
  # Stands in for the job's cached article fetcher: canned pictures and video searches per article.
  class FakeArticles
    def initialize(pictures = {}, videos = {})
      @pictures = pictures
      @videos = videos
    end

    def prefetch(_articles) = nil
    def images(article) = @pictures.fetch(article, [])
    def video_query(article) = @videos[article]
  end

  # Describes everything as usable, the clip first, and records what it was given.
  class FakeCataloger
    attr_reader :items

    def initialize(error: nil)
      @error = error
    end

    def call(topic:, items:)
      raise @error if @error

      @items = items
      entries = items.each_with_index.map do |item, index|
        Ai::MediaCatalog::Entry.new(id: "m#{index + 1}", item: item, shows: "Shot #{index + 1}", people: [], year: "1922",
                                    kind: "action", usable: true)
      end
      Ai::MediaCatalog::Result.new(entries: entries, failed: [], total_tokens: 5_000, cost_usd: BigDecimal("0.03"))
    end
  end

  class FakeVideos
    def initialize(videos) = @videos = videos
    def search(_query, limit: 2) = @videos.first(limit)
  end

  # Gives the pictures listed per paragraph number, and records its arguments.
  class FakePlanner
    attr_reader :args

    def initialize(picks)
      @picks = picks
    end

    def call(**args)
      @args = args
      catalog = args[:catalog].index_by { |picture| picture["id"] }
      shots = args[:paragraphs].each_with_index.map do |text, index|
        Ai::ShotPlanner::Shot.new(paragraph: index + 1, text: text, pictures: catalog.values_at(*@picks.fetch(index + 1, [])), ai_prompt: nil)
      end
      Ai::ShotPlanner::Result.new(shots: shots, dropped: [], total_tokens: 9_000, cost_usd: BigDecimal("0.02"))
    end
  end

  setup do
    @project = users(:one).projects.create!(prompt: "Prince Philip's escape from Corfu", tone: "dramatic", target_length_minutes: 3,
                                            settings: { "research" => { "key" => "k1", "articles" => [ "HMS Calypso", "Corfu" ] } })
  end

  def picture(name, article)
    Media::ImageResult.new(provider: "wikipedia_article", image_url: "https://upload.wikimedia.org/#{name}.jpg",
                           page_url: "https://commons.wikimedia.org/wiki/File:#{name}.jpg", credit: "Archive", license: "Public domain",
                           description: "#{name} #{"x" * 300}", categories: (1..12).map { |n| "Category #{n}" }, source_article: article)
  end

  def clip(name, title)
    Media::VideoResult.new(provider: "wikimedia_commons", title: title, video_url: "https://upload.wikimedia.org/#{name}.webm",
                           poster_url: "https://upload.wikimedia.org/#{name}.jpg", page_url: "https://commons.wikimedia.org/wiki/File:#{name}.webm",
                           credit: "Archive", license: "Public domain", duration_ms: 30_000)
  end

  def build(cataloger: FakeCataloger.new)
    articles = FakeArticles.new({ "HMS Calypso" => [ picture("Calypso_1", "HMS Calypso"), picture("Calypso_2", "HMS Calypso"),
                                                     picture("Calypso_parody", "HMS Calypso") ],
                                  "Corfu" => [ picture("Corfu_1", "Corfu") ] },
                                { "HMS Calypso" => "Calypso footage" })
    videos = FakeVideos.new([ clip("Calypso_at_sea", "HMS Calypso at sea, 1922"), clip("Freight_train", "Freight train in Seattle") ])
    PictureCatalog.new(articles: articles, cataloger: cataloger, videos: videos).build(@project)
    cataloger
  end

  test "catalogs the research articles' pictures in turns and their related clips, and keeps it short" do
    cataloger = build

    assert_equal %w[Calypso_at_sea Calypso_1 Corfu_1 Calypso_2],
                 cataloger.items.map { |item| item.page_url[/File:(.+)\.\w+\z/, 1] }, "turns between articles; no parody, no unrelated clip"
    catalog = @project.reload.settings["catalog"]
    assert_equal "k1", @project.settings["catalog_key"]
    assert_equal({ "id" => "m1", "shows" => "Shot 1", "people" => [], "year" => "1922", "kind" => "action", "usable" => true,
                   "provider" => "wikimedia_commons", "page_url" => "https://commons.wikimedia.org/wiki/File:Calypso_at_sea.webm",
                   "credit" => "Archive", "license" => "Public domain", "media_type" => "video",
                   "url" => "https://upload.wikimedia.org/Calypso_at_sea.webm", "poster_url" => "https://upload.wikimedia.org/Calypso_at_sea.jpg",
                   "duration_ms" => 30_000 }, catalog.first)
    picture = catalog.second
    assert_equal [ "image", "https://upload.wikimedia.org/Calypso_1.jpg", "HMS Calypso" ], picture.values_at("media_type", "url", "source_article")
    assert_equal 200, picture["description"].length
    assert_equal 8, picture["categories"].size
    assert_equal BigDecimal("0.03"), @project.api_usages.find_by!(operation: "media_catalog").cost_usd
  end

  test "the same research keeps its catalog; new research or none replaces it" do
    build
    assert_nil build.items, "not looked at again"
    assert_equal 1, @project.api_usages.where(operation: "media_catalog").count

    @project.merge_settings!({ "research" => { "key" => "k2", "articles" => [] } })
    build
    assert_nil @project.reload.settings["catalog"], "an older catalog never reaches a new script"
  end

  test "a failed catalog leaves the video to be made as before; an empty provider account stops it" do
    assert_nil build(cataloger: FakeCataloger.new(error: Ai::Error.new("down"))).items
    assert_nil @project.reload.settings["catalog"]

    assert_raises(Ai::OutOfCredits) { build(cataloger: FakeCataloger.new(error: Ai::OutOfCredits.new("empty"))) }
  end

  test "gives each scene its catalog picture, the others as alternatives, and tells the planner the opening" do
    build
    texts = [ "The Calypso reached Corfu.", "A baby was carried aboard.", "They sailed away.", "Paris, years later." ]
    scenes = texts.each_with_index.map do |text, index|
      @project.scenes.create!(position: index + 1, text: text, start_ms: index * 12_000, duration_ms: 12_000)
    end
    upload = scenes.fourth.images.build(provider: SceneImage::UPLOAD_PROVIDER, credit: "Your upload", license: "Provided by you", selected: true)
    upload.file.attach(io: StringIO.new("\x89PNG".b), filename: "mine.png", content_type: "image/png")
    upload.save!
    planner = FakePlanner.new({ 1 => %w[m1 m3], 2 => %w[m2], 4 => %w[m4] })

    PictureCatalog.new(planner: planner).assign(@project)

    assert_equal 4, planner.args[:max_ai_images], "any scene may be left for an AI image"
    assert_equal 3, planner.args[:opening], "the scenes that start in the first 30 seconds"
    first, second, third, fourth = scenes.each(&:reload)
    assert_equal [ "https://upload.wikimedia.org/Calypso_at_sea.webm", "https://upload.wikimedia.org/Corfu_1.jpg" ], first.images.map(&:image_url)
    clip = first.selected_image
    assert_equal [ "video", "https://upload.wikimedia.org/Calypso_at_sea.jpg", 30_000 ], [ clip.media_type, clip.poster_url, clip.duration_ms ]
    assert_equal "verified", first.media_check
    assert_equal "From the video's picture catalog: Shot 1", first.media_note
    assert_equal "https://upload.wikimedia.org/Calypso_1.jpg", second.selected_image.image_url
    assert_equal "HMS Calypso", second.selected_image.source_article
    assert_empty third.images, "left for the search"
    assert_nil third.media_check
    assert_equal [ upload ], fourth.images.to_a, "the user's own picture stays"
    assert_equal BigDecimal("0.02"), @project.api_usages.find_by!(operation: "shot_plan").cost_usd
  end

  test "without a catalog, scenes are left for the search" do
    @project.scenes.create!(position: 1, text: "The Calypso reached Corfu.", start_ms: 0, duration_ms: 4_000)
    planner = FakePlanner.new({})

    PictureCatalog.new(planner: planner).assign(@project)

    assert_nil planner.args
  end
end
