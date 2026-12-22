require "test_helper"

class FindSceneImagesJobTest < ActiveJob::TestCase
  # A Commons file page for a fake result, named so it fits the test scenes about Tesla in Croatia
  # the way real search results name what they show.
  def self.file_page(name)
    "https://commons.wikimedia.org/wiki/File:Nikola_Tesla_in_Croatia_#{name.to_s.parameterize.underscore}.jpg"
  end

  # Returns one fixed candidate per query, and can be told to fail.
  class FakeSearch
    def initialize(error: nil, provider: "wikimedia_commons")
      @error = error
      @provider = provider
    end

    def search(query, limit: 3)
      raise @error if @error

      [ Media::ImageResult.new(provider: @provider, image_url: "https://img.example/#{query.parameterize}.jpg",
                               page_url: FindSceneImagesJobTest.file_page(query), credit: "Jane",
                               license: "CC BY 4.0") ]
    end
  end

  # Records each query, so tests can see whether keyword search ran at all.
  class CountingSearch < FakeSearch
    attr_reader :queries

    def initialize(...)
      super
      @queries = []
    end

    def search(query, limit: 3)
      @queries << query
      super
    end
  end

  # Stands in for Wikipedia: canned pictures per article, none for any other title.
  class FakeArticles
    attr_reader :calls

    def initialize(pictures = {})
      @pictures = pictures
      @calls = []
    end

    def images(article)
      @calls << article
      @pictures.fetch(article, [])
    end
  end

  # Stands in for the articles' Commons categories: canned pictures and video searches per article.
  class FakeCategories
    def initialize(pictures = {}, videos: {}, error: nil)
      @pictures = pictures
      @videos = videos
      @error = error
    end

    def images(article)
      raise @error if @error

      @pictures.fetch(article, [])
    end

    def video_query(article)
      raise @error if @error

      @videos[article]
    end
  end

  # Stands in for the Director: plans like the given planner, with facts, or fails when told to.
  class FakeDirector
    attr_reader :calls

    def initialize(planner: FakePlanner.new(articles: [ "Nikola Tesla" ]), error: nil)
      @planner = planner
      @error = error
      @calls = 0
    end

    def plan(topic:, scenes:)
      @calls += 1
      raise @error if @error

      result = @planner.call(topic: topic, scenes: scenes).with(total_tokens: 28_000, cost_usd: BigDecimal("0.26"))
      Ai::Director::Plan.new(result: result, facts: [ "Tesla was born in Smiljan in 1856." ], searches: 3, dropped_articles: [])
    end
  end

  # Stands in for the scene planner, so no test makes a paid call. Counts how often it is called.
  class FakePlanner
    attr_reader :calls, :received

    def initialize(error: nil, plans: nil, queries: nil, topic_depiction: "normal", articles: [], beat_articles: {},
                   subject_type: "real_person", intent: nil)
      @error = error
      @intent = intent
      @subject_type = subject_type
      @plans = plans
      @queries = queries
      @topic_depiction = topic_depiction
      @articles = articles
      @beat_articles = beat_articles
      @calls = 0
    end

    def call(topic:, scenes:, research: nil, pictures: [])
      @calls += 1
      @received = { research: research, pictures: pictures }
      raise @error if @error

      plans = @plans || scenes.to_h do |scene|
        [ scene.position, Ai::ScenePlanner::Plan.new(position: scene.position, visual_intent: @intent || "Scene #{scene.position}",
          subject_type: @subject_type, search_queries: @queries || [ "Tesla #{scene.position}" ], ai_fallback_allowed: true,
          articles: @beat_articles.fetch(scene.position, [])) ]
      end
      Ai::ScenePlanner::Result.new(plans: plans, total_tokens: 700, cost_usd: BigDecimal("0.0001"), topic_depiction: @topic_depiction,
                                   articles: @articles)
    end
  end

  setup do
    @project = users(:one).projects.create!(prompt: "Nikola Tesla", tone: "documentary", target_length_minutes: 3)
    @project.scripts.create!(body: "Nikola Tesla was born in Croatia. " * 20, version: 1)
    @project.script_ready!
    @track = @project.create_voice_track!(kind: "voice", voice_name: "sarah", speed: 1.0, duration_ms: 60_000,
      script_digest: @project.latest_script.digest, confirmed_at: Time.current)
    @track.file.attach(io: StringIO.new("mp3"), filename: "n.mp3", content_type: "audio/mpeg")
    @track.update!(status: "ready")
  end

  # Returns the given videos for every query (none by default), and can be told to fail.
  class FakeVideoSearch
    attr_reader :queries

    def initialize(videos: [], error: nil)
      @videos = videos
      @error = error
      @queries = []
    end

    def search(query, limit: 2)
      @queries << query
      raise @error if @error

      @videos.first(limit)
    end
  end

  # Stands in for the picture check: approves the first candidate unless told otherwise.
  class FakeVerifier
    attr_reader :calls

    def initialize(choose: ->(candidates) { candidates.first&.id }, error: nil, faces: false)
      @choose = choose
      @error = error
      @faces = faces
      @calls = 0
    end

    def call(scene:, candidates:)
      @calls += 1
      raise @error if @error

      Ai::ImageVerifier::Result.new(choice_id: @choose.call(candidates), reason: "Shows the scene.", total_tokens: 900,
                                    cost_usd: BigDecimal("0.0002"), faces: @faces)
    end
  end

  # Stands in for the picture scout: finds nothing unless told what to choose for a scene.
  class FakeScout
    attr_reader :calls

    def initialize(choose: ->(_scene) { nil })
      @choose = choose
      @calls = []
    end

    def call(scene:, used_urls: [])
      @calls << { position: scene.position, used_urls: used_urls.dup }
      Ai::PictureScout::Result.new(choice: @choose.call(scene), reason: "Found it.", total_tokens: 30_000,
                                   cost_usd: BigDecimal("0.012"))
    end
  end

  class FakeRewriter
    attr_reader :calls

    def initialize(queries: [])
      @queries = queries
      @calls = 0
    end

    def call(topic:, scenes:)
      @calls += 1
      Ai::QueryRewriter::Result.new(queries: scenes.to_h { |scene| [ scene.position, @queries ] }, total_tokens: 300,
                                    cost_usd: BigDecimal("0.0001"))
    end
  end

  def run_job(commons: FakeSearch.new, pixabay: nil, planner: FakePlanner.new, videos: FakeVideoSearch.new,
              verifier: FakeVerifier.new, scout: FakeScout.new, articles: FakeArticles.new, director: nil,
              categories: FakeCategories.new, pixabay_key: nil, pixabay_videos: FakeVideoSearch.new, fingerprint: FakeFingerprint.new)
    with_pixabay_key(pixabay_key) do
      with_stubbed_method(Ai::Director, :enabled?, -> { !director.nil? }) do
        with_stubbed_new(Ai::Director, director) do
          with_stubbed_new(Media::CommonsCategoryImages, categories) do
            with_stubbed_new(Media::PixabayVideoSearch, pixabay_videos) do
              run_services(commons:, pixabay:, planner:, videos:, verifier:, scout:, articles:, fingerprint:)
            end
          end
        end
      end
    end
  end

  # The developer's .env may hold a real key; each test decides whether Pixabay is on.
  def with_pixabay_key(key)
    original = ENV["PIXABAY_API_KEY"]
    ENV["PIXABAY_API_KEY"] = key
    yield
  ensure
    ENV["PIXABAY_API_KEY"] = original
  end

  # Stands in for Media::ImageFingerprint: each picture looks different unless twins maps its URL to
  # another's ({ url => same_as_url }).
  class FakeFingerprint
    def initialize(twins = {})
      @twins = twins
    end

    # 256 bits, like the real fingerprint: different pictures land about 128 bits apart.
    def call(media)
      key = media.image_url.presence || "stored-#{media.id}"
      Digest::SHA256.hexdigest(@twins[key] || key).to_i(16)
    end
  end

  def run_services(commons:, pixabay:, planner:, videos:, verifier:, scout:, articles:, fingerprint: FakeFingerprint.new)
    with_stubbed_new(Media::ImageFingerprint, fingerprint) do
    with_stubbed_new(Media::CommonsSearch, commons) do
      with_stubbed_new(Media::WikipediaArticleImages, articles) do
        with_stubbed_new(Media::CommonsVideoSearch, videos) do
          with_stubbed_new(Media::PixabaySearch, pixabay || FakeSearch.new(provider: "pixabay")) do
            with_stubbed_new(Ai::ScenePlanner, planner) do
              with_stubbed_new(Ai::ImageVerifier, verifier) do
                with_stubbed_new(Ai::PictureScout, scout) do
                  FindSceneImagesJob.perform_now(@project)
                end
              end
            end
          end
        end
      end
    end
    end
  end

  def article_picture(name, description: "Nikola Tesla in Croatia")
    Media::ImageResult.new(provider: "wikipedia_article", image_url: "https://upload.wikimedia.org/#{name}.jpg",
                           page_url: "https://en.wikipedia.org/wiki/File:#{name}.jpg", credit: "Archive",
                           license: "Public domain", description: description, source_article: "Nikola Tesla")
  end

  # Titled so it matches the fake planner's queries ("Tesla 1", "Partition 4").
  def video(name, duration_ms: 60_000, title: "Tesla and Partition footage #{name}")
    Media::VideoResult.new(provider: "wikimedia_commons", title: title, video_url: "https://upload.wikimedia.org/#{name}.webm",
                           poster_url: "https://upload.wikimedia.org/#{name}.jpg", page_url: "https://commons.example/#{name}",
                           credit: "Archive", license: "Public domain", duration_ms: duration_ms)
  end

  test "creates timed scenes and stores the first candidate as selected" do
    run_job

    scenes = @project.reload.scenes
    assert scenes.size >= 5
    assert_equal 60_000, scenes.last.end_ms
    scenes.each do |scene|
      assert scene.selected_image.present?
      assert_equal "Jane", scene.selected_image.credit
      assert_equal "CC BY 4.0", scene.selected_image.license
    end
  end

  test "uses the planner's first query for each scene and records its cost" do
    plan = Ai::ScenePlanner::Plan.new(position: 1, visual_intent: "Portrait", subject_type: "real_person",
                                      search_queries: [ "Nikola Tesla 1890" ], ai_fallback_allowed: false)

    run_job(planner: FakePlanner.new(plans: { 1 => plan }.merge((2..6).to_h { |n| [ n, plan.with(position: n) ] })))

    first = @project.scenes.find_by(position: 1)
    assert_equal "Nikola Tesla 1890", first.search_query
    assert_equal "real_person", first.plan["subject_type"]
    assert_equal 700, @project.api_usages.find_by(operation: "scene_plan").units
  end

  test "the Director researches and plans when real pictures are wanted, and its facts are kept" do
    planner = FakePlanner.new
    director = FakeDirector.new

    run_job(planner: planner, director: director)

    @project.reload
    assert_equal 1, director.calls
    assert_equal 0, planner.calls
    assert_equal [ "Tesla was born in Smiljan in 1856." ], @project.settings["facts"]
    assert_equal [ "Nikola Tesla" ], @project.settings["articles"]
    usage = @project.api_usages.find_by(operation: "director_plan")
    assert_equal BigDecimal("0.26"), usage.cost_usd
    assert_nil @project.api_usages.find_by(operation: "scene_plan")
    assert @project.scenes.all? { |scene| scene.search_query.present? }
  end

  test "with stored research, the cheap planner plans from it, sees its pictures, and the Director isn't paid" do
    @project.update!(settings: { "research" => { "key" => "k", "facts" => [ "Tesla moved to New York in 1884." ],
                                                  "articles" => [ "Nikola Tesla" ], "visual_subjects" => [] } })
    portrait = article_picture("Tesla_portrait_1890", description: "Portrait of Nikola Tesla in Croatia")
    articles = FakeArticles.new({ "Nikola Tesla" => [ portrait ] })
    planner = FakePlanner.new
    director = FakeDirector.new

    run_job(planner: planner, director: director, articles: articles)

    assert_equal 0, director.calls
    assert_equal [ "Tesla moved to New York in 1884." ], planner.received[:research]["facts"]
    assert_equal [ "Tesla portrait 1890; article: Nikola Tesla" ], planner.received[:pictures]
    assert_equal [ "Tesla moved to New York in 1884." ], @project.reload.settings["facts"]
    assert_equal [ "Nikola Tesla" ], articles.calls, "each article is fetched once, before and after planning"
    assert_includes @project.scenes.first.images.map(&:provider), "wikipedia_article"
    assert_nil @project.api_usages.find_by(operation: "director_plan")
  end

  test "when the Director fails, the scene planner plans instead" do
    planner = FakePlanner.new
    director = FakeDirector.new(error: Ai::Error.new("Research call failed: timeout"))

    run_job(planner: planner, director: director)

    @project.reload
    assert_equal 1, planner.calls
    assert_equal [], @project.settings["facts"]
    assert @project.api_usages.find_by(operation: "scene_plan")
    assert @project.scenes.all? { |scene| scene.search_error.nil? || scene.search_error != FindSceneImagesJob::PLANNING_FAILED }
  end

  test "the Director is not paid for when every scene will be an AI image" do
    @project.update!(settings: @project.settings.merge("image_mode" => "ai_all"))
    director = FakeDirector.new

    run_job(director: director)

    assert_equal 0, director.calls
    assert @project.api_usages.find_by(operation: "scene_plan")
  end

  test "an unchanged script reuses the existing plan instead of calling the planner again" do
    planner = FakePlanner.new
    run_job(planner: planner)
    scene_ids = @project.reload.scenes.pluck(:id)

    run_job(planner: planner)

    assert_equal 1, planner.calls
    assert_equal scene_ids, @project.reload.scenes.pluck(:id)
    assert_equal 1, @project.api_usages.where(operation: "scene_plan").count
  end

  test "an edited script plans again" do
    planner = FakePlanner.new
    run_job(planner: planner)
    @project.latest_script.update!(body: "A completely new narration about Tesla's later years. " * 20)

    run_job(planner: planner)

    assert_equal 2, planner.calls
  end

  test "when planning fails, scenes get a retry message, no images are searched, and no plan is kept" do
    run_job(planner: FakePlanner.new(error: Ai::Error.new("Text generation failed: quota")))

    scenes = @project.reload.scenes
    assert scenes.any?
    assert scenes.all? { |scene| scene.search_error == FindSceneImagesJob::PLANNING_FAILED }
    assert scenes.all? { |scene| scene.images.empty? }
    assert_nil @project.api_usages.find_by(operation: "scene_plan")
    assert_nil @project.settings["scene_key"]
  end

  test "a failed search leaves that scene with a message and the others still work" do
    run_job(commons: FakeSearch.new(error: Media::Error.new("upload.wikimedia.org could not be used")))

    scenes = @project.reload.scenes
    assert scenes.all? { |scene| scene.search_error.present? }
    assert scenes.all? { |scene| scene.images.reject(&:filler?).empty? }
  end

  test "Pixabay is added only when there are fewer Commons results than the limit" do
    run_job(commons: FakeSearch.new, pixabay: FakeSearch.new(provider: "pixabay"), pixabay_key: "key")

    assert @project.reload.scenes.first.images.map(&:provider).include?("wikimedia_commons")
  end

  test "Pixabay photos are searched for places and moods" do
    pixabay = CountingSearch.new(provider: "pixabay")
    run_job(commons: FixedSearch.new([]), pixabay: pixabay, planner: FakePlanner.new(subject_type: "real_place"), pixabay_key: "key")

    assert_not_empty pixabay.queries
  end

  test "Pixabay photos are never searched for a person or a past event" do
    pixabay = CountingSearch.new(provider: "pixabay")
    run_job(commons: FixedSearch.new([]), pixabay: pixabay, planner: FakePlanner.new(subject_type: "real_person"), pixabay_key: "key")

    assert_empty pixabay.queries
  end

  test "clears the searching flag when finished" do
    @project.update!(settings: { "scenes_searching" => true })

    run_job

    assert_nil @project.reload.settings["scenes_searching"]
  end

  test "refuses to run before the voice is confirmed" do
    @track.update!(confirmed_at: nil)

    assert_raises(Ai::Error) { run_job }
  end

  # Finds results only for the queries it is given, and records every search.
  class PickySearch
    attr_reader :queries

    def initialize(found:, failing: [])
      @found = found
      @failing = failing
      @queries = []
    end

    def search(query, limit: 3)
      @queries << query
      raise Media::Error, "api.wikimedia.org responded with 500" if @failing.include?(query)
      return [] unless @found.include?(query)

      Array.new(limit) do |i|
        Media::ImageResult.new(provider: "wikimedia_commons", image_url: "https://img.example/#{query.parameterize}-#{i}.jpg",
                               page_url: FindSceneImagesJobTest.file_page("#{query} #{("a".."z").to_a[i]}"), credit: "Jane",
                               license: "CC0")
      end
    end
  end

  def single_plan(queries)
    FakePlanner.new(queries: queries)
  end

  test "falls back to broader queries when the planner's queries find nothing" do
    search = PickySearch.new(found: [ "Karachi harbour" ])

    run_job(commons: search, planner: single_plan([ "Karachi harbour 1876", "historical Karachi harbour" ]))

    scene = @project.reload.scenes.first
    assert_equal FindSceneImagesJob::MAX_CHECKED, scene.images.count
    assert_equal "Karachi harbour 1876", search.queries.first
    assert_equal "Karachi harbour", search.queries.last
    assert search.queries.all? { |query| query.split.size >= 2 }, search.queries.inspect
    assert_nil scene.search_error
  end

  test "a failed search moves on to the next query instead of failing the scene" do
    search = PickySearch.new(found: [ "Karachi" ], failing: [ "Karachi 1876" ])

    run_job(commons: search, planner: single_plan([ "Karachi 1876", "Karachi" ]))

    scene = @project.reload.scenes.first
    assert_equal FindSceneImagesJob::MAX_CHECKED, scene.images.count
    assert_nil scene.search_error
  end

  test "stops after the per-scene search limit" do
    search = PickySearch.new(found: [])

    run_job(commons: search, planner: single_plan([ "one two three four five six seven" ]))

    scenes = @project.reload.scenes.size
    assert_equal FindSceneImagesJob::MAX_SEARCHES_PER_SCENE * scenes, search.queries.size
  end

  test "the hook scenes look for video first and select it" do
    videos = FakeVideoSearch.new(videos: [ video("refugees"), video("train") ])

    run_job(videos: videos)

    first = @project.reload.scenes.find_by(position: 1)
    selected = first.selected_image
    assert selected.video?
    assert_equal "https://upload.wikimedia.org/refugees.webm", selected.image_url
    assert_equal "https://upload.wikimedia.org/refugees.jpg", selected.poster_url
    assert_equal 15_000, selected.clip_start_ms, "a quarter of the way into a 60 s video"
    assert first.images.reject(&:video?).any?, "images are kept as alternatives"
  end

  test "later scenes stay on images unless the planner prefers video" do
    videos = FakeVideoSearch.new(videos: [ video("refugees") ])

    run_job(videos: videos)

    later = @project.reload.scenes.find_by(position: 3)
    assert_not later.selected_image.video?
    assert later.images.none?(&:video?)
  end

  test "a scene the planner marks for video gets video even when it isn't a hook scene" do
    planner = FakePlanner.new(plans: nil)
    planner.define_singleton_method(:call) do |topic:, scenes:, **|
      plans = scenes.to_h do |scene|
        [ scene.position, Ai::ScenePlanner::Plan.new(position: scene.position, visual_intent: "x", subject_type: "historical_event",
            search_queries: [ "Partition #{scene.position}" ], ai_fallback_allowed: true, prefer: "video") ]
      end
      Ai::ScenePlanner::Result.new(plans: plans, total_tokens: 700, cost_usd: BigDecimal("0.0001"))
    end

    # A different video per query, so the no-repeat rule doesn't get in the way.
    per_query = Object.new
    per_query.define_singleton_method(:search) { |query, limit:| [ video_for(query) ] }
    test_case = self
    per_query.define_singleton_method(:video_for) { |query| test_case.video(query.parameterize) }

    run_job(planner: planner, videos: per_query)

    assert @project.reload.scenes.find_by(position: 4).selected_image.video?
  end

  test "a failed video search leaves the scene with images" do
    run_job(videos: FakeVideoSearch.new(error: Media::Error.new("api.wikimedia.org responded with 500")))

    first = @project.reload.scenes.find_by(position: 1)
    assert_nil first.search_error
    assert first.selected_image.present?
    assert_not first.selected_image.video?
  end

  test "a short video starts at the beginning so the scene fits" do
    run_job(videos: FakeVideoSearch.new(videos: [ video("short", duration_ms: 8_000) ]))

    assert_equal 0, @project.reload.scenes.find_by(position: 1).selected_image.clip_start_ms
  end

  test "a video whose title shares no word with the query is not used" do
    off_topic = video("wall", title: "Tear down this wall")

    run_job(videos: FakeVideoSearch.new(videos: [ off_topic ]))

    assert @project.reload.scenes.find_by(position: 1).images.none?(&:video?)
  end

  test "a video whose title shares only one word with a longer query is not used" do
    videos = FakeVideoSearch.new(videos: [ video("train", title: "Inbound train at Science Park portal, 2020"),
                                           video("elevated", title: "Atlantic Avenue Elevated train, 1919") ])

    run_job(planner: single_plan([ "Atlantic Avenue Elevated train" ]), videos: videos)

    titles = @project.reload.scenes.find_by(position: 1).images.select(&:video?).map(&:image_url)
    assert_equal [ "https://upload.wikimedia.org/elevated.webm" ], titles
  end

  test "when the AI provider is out of credit the run stops instead of keeping unchecked pictures" do
    verifier = FakeVerifier.new(error: Ai::OutOfCredits.new("Text generation failed: 429"))
    scout = FakeScout.new

    assert_raises(Ai::OutOfCredits) { run_job(verifier: verifier, scout: scout) }
    assert_operator verifier.calls, :<=, FindSceneImagesJob::CHECK_THREADS, "no new checks start once one is out of credit"
    assert_empty scout.calls
    assert_nil @project.reload.settings["scenes_searching"]
  end

  def place_plan(subject_type, queries: [ "Corfu Mon Repos 1921", "Corfu" ])
    plan = Ai::ScenePlanner::Plan.new(position: 1, visual_intent: "The island", subject_type: subject_type,
                                      search_queries: queries, ai_fallback_allowed: true)
    FakePlanner.new(plans: (1..6).to_h { |n| [ n, plan.with(position: n) ] })
  end

  def pixabay_clip(name)
    Media::VideoResult.new(provider: "pixabay", title: "corfu, greece, sea", video_url: "https://cdn.pixabay.com/#{name}.mp4",
                           poster_url: "https://cdn.pixabay.com/#{name}.jpg", page_url: "https://pixabay.com/videos/#{name}/",
                           credit: "G_VIDEOMAKER on Pixabay", license: "Pixabay Content License", duration_ms: 15_000)
  end

  test "a scene about a real place gets Pixabay footage of it, searched by its broadest query first" do
    clips = FakeVideoSearch.new(videos: [ pixabay_clip("corfu") ])

    run_job(planner: place_plan("real_place"), pixabay_key: "key", pixabay_videos: clips)

    assert_equal "Corfu", clips.queries.first
    scene = @project.reload.scenes.first
    assert scene.selected_image.video?
    assert_equal "pixabay", scene.selected_image.provider
    assert_equal "G_VIDEOMAKER on Pixabay", scene.selected_image.credit
  end

  test "Pixabay footage never stands in for a historical event, and is off without a key" do
    clips = FakeVideoSearch.new(videos: [ pixabay_clip("corfu") ])
    run_job(planner: place_plan("historical_event"), pixabay_key: "key", pixabay_videos: clips)
    assert_empty clips.queries

    run_job(planner: place_plan("real_place"), pixabay_key: nil, pixabay_videos: clips)
    assert_empty clips.queries
  end

  test "Commons footage comes before Pixabay" do
    clips = FakeVideoSearch.new(videos: [ pixabay_clip("corfu") ])
    commons_videos = FakeVideoSearch.new(videos: [ video("corfu", title: "Corfu Mon Repos 1921 newsreel") ])

    run_job(planner: place_plan("real_place"), pixabay_key: "key", pixabay_videos: clips, videos: commons_videos)

    assert_empty clips.queries
    assert_equal "wikimedia_commons", @project.reload.scenes.first.selected_image.provider
  end

  test "videos use only the planner's own queries, not broadened ones" do
    videos = FakeVideoSearch.new(videos: [])

    run_job(planner: single_plan([ "Karachi 1876 harbour" ]), videos: videos)

    assert_equal [ "Karachi 1876 harbour" ], videos.queries.uniq
  end

  # Finds the given pictures for every query.
  class FixedSearch
    def initialize(results)
      @results = results
    end

    def search(_query, limit: 3)
      @results.first(limit)
    end
  end

  def found_picture(title, **details)
    Media::ImageResult.new(provider: "wikimedia_commons", image_url: "https://upload.wikimedia.org/#{title.parameterize}.jpg",
                           page_url: "https://commons.wikimedia.org/wiki/File:#{title.tr(" ", "_")}.jpg", credit: "Jane",
                           license: "CC0", **details)
  end

  test "only the best-scored candidates are kept, so the picture check sees no unrelated ones" do
    fitting = found_picture("Nikola Tesla in his Croatian birthplace")
    unrelated = found_picture("Madame Tussauds wax figures London")

    run_job(commons: FixedSearch.new([ unrelated, fitting ]))

    scene = @project.reload.scenes.first
    assert_equal [ fitting.image_url ], scene.images.pluck(:image_url)
    assert scene.selected_image.present?
  end

  test "a scene about a real subject with nothing that fits gets an AI suggestion and filler footage meanwhile" do
    run_job(commons: FixedSearch.new([ found_picture("Madame Tussauds wax figures London") ]))

    scene = @project.reload.scenes.first
    assert scene.ai_suggested?
    assert scene.selected_image.filler?, "filler footage stands in until the AI image is made"
    assert_equal({ "needs_ai" => @project.scenes.count }, @project.settings["picture_sources"])
  end

  test "records how many scenes each source filled" do
    run_job(commons: FixedSearch.new([]), planner: FakePlanner.new(subject_type: "abstract"))

    assert_equal({ "filler" => @project.scenes.count }, @project.reload.settings["picture_sources"])
  end

  test "a mood scene with nothing that fits gets filler footage, not an AI image or the scout" do
    scout = FakeScout.new
    verifier = FakeVerifier.new

    run_job(commons: FixedSearch.new([]), planner: FakePlanner.new(subject_type: "abstract"), scout: scout, verifier: verifier)

    scenes = @project.reload.scenes
    assert scenes.all? { |scene| scene.media_check == "filler" && scene.selected_image&.filler? }
    assert_equal FindSceneImagesJob::FILLER_NOTE, scenes.first.media_note
    assert_empty scout.calls
    assert_equal 0, verifier.calls
  end

  test "a generic scene with people in it gets an AI suggestion, not landscape filler (project 69)" do
    run_job(commons: FixedSearch.new([]),
            planner: FakePlanner.new(subject_type: "generic_scene", intent: "Medium shot of a martial arts studio with students training"))

    scene = @project.reload.scenes.first
    assert scene.ai_suggested?
    assert_not_equal "filler", scene.media_check
  end

  test "a historical video's filler footage is never modern" do
    @project.update!(settings: { "research" => { "key" => "k", "facts" => [ "Philip left Corfu in 1922." ], "articles" => [] } })
    @project.latest_script.update!(body: "The ship reached the busy harbour docks of the city. " * 20)

    run_job(commons: FixedSearch.new([]), planner: FakePlanner.new(subject_type: "abstract"))

    modern = Media::Fillers.clips.select { |clip| clip.era == "modern" }.map(&:video_url)
    assert @project.reload.scenes.none? { |scene| modern.include?(scene.selected_image.image_url) }
  end

  test "filler footage isn't repeated while other clips are left" do
    run_job(commons: FixedSearch.new([]), planner: FakePlanner.new(subject_type: "abstract"))

    urls = @project.reload.scenes.map { |scene| scene.selected_image.image_url }
    assert_equal urls.size, urls.uniq.size
  end

  test "a mood scene whose candidates all fail the check gets filler footage" do
    run_job(planner: FakePlanner.new(subject_type: "generic_scene"), verifier: FakeVerifier.new(choose: ->(_candidates) { nil }))

    scene = @project.reload.scenes.first
    assert_equal "filler", scene.media_check
    assert scene.selected_image.filler?
  end

  test "a picture that passes the check is selected and marked checked" do
    run_job

    scene = @project.reload.scenes.first
    assert_equal "verified", scene.media_check
    assert_equal "Shows the scene.", scene.media_note
    assert scene.selected_image.present?
    assert @project.api_usages.where(operation: "image_check").exists?
  end

  test "when no picture passes, the scene's picture is deselected and an AI image is suggested" do
    run_job(verifier: FakeVerifier.new(choose: ->(_candidates) { nil }))

    scene = @project.reload.scenes.first
    assert scene.ai_suggested?
    assert scene.selected_image.filler?, "filler footage stands in until the AI image is made"
    assert_match "No real picture fits", scene.media_note
    assert scene.images.reject(&:filler?).any?, "candidates stay available for a manual pick"
  end

  test "a failed picture check flags the scene for review and keeps its picture" do
    run_job(verifier: FakeVerifier.new(error: Ai::Error.new("Text generation failed: quota")))

    scene = @project.reload.scenes.first
    assert_nil scene.media_check
    assert_match "Review this scene yourself", scene.media_note
    assert scene.selected_image.present?
  end

  test "AI-for-every-scene mode skips searching and suggests AI everywhere" do
    @project.update!(settings: { "image_mode" => "ai_all" })
    search = PickySearch.new(found: [ "Karachi" ])
    verifier = FakeVerifier.new

    run_job(commons: search, verifier: verifier)

    assert_empty search.queries
    assert_equal 0, verifier.calls
    assert @project.reload.scenes.all?(&:ai_suggested?)
  end

  test "the pool gathers candidates from all of the planner's queries, not just the first that answers" do
    search = PickySearch.new(found: [ "Culebra Cut steam shovel", "Gatun Locks construction" ])

    run_job(commons: search, planner: single_plan([ "Culebra Cut steam shovel", "Gatun Locks construction", "Panama Canal" ]))

    assert_includes search.queries, "Culebra Cut steam shovel"
    assert_includes search.queries, "Gatun Locks construction"
    assert_equal FindSceneImagesJob::MAX_CHECKED, @project.reload.scenes.first.images.count
  end

  def scout_find(name)
    Media::ImageResult.new(provider: "commons_category", image_url: "https://upload.wikimedia.org/#{name}.jpg",
                           page_url: "https://commons.wikimedia.org/wiki/File:#{name}.jpg", credit: "City Archives",
                           license: "Public domain", source_article: "Panama Canal")
  end

  test "a scene left without a picture gets the scout, and its checked choice is selected and credited" do
    scout = FakeScout.new(choose: ->(scene) { scout_find("Culebra_Cut_1913") if scene.position == 1 })

    run_job(commons: PickySearch.new(found: []), planner: single_plan([ "Panama Canal workers digging" ]), scout: scout)

    scene = @project.reload.scenes.first
    assert_equal "verified", scene.media_check
    assert_equal "https://upload.wikimedia.org/Culebra_Cut_1913.jpg", scene.selected_image.image_url
    assert_equal "City Archives", scene.selected_image.credit
    assert_equal "commons_category", scene.selected_image.provider
    assert_equal BigDecimal("0.012") * scout.calls.size, @project.api_usages.where(operation: "picture_scout").sum(:cost_usd)
    assert @project.scenes.drop(1).all?(&:ai_suggested?), "scenes the scout found nothing for keep their AI suggestion"
  end

  test "a scout choice that fails the picture check leaves the AI suggestion" do
    scout = FakeScout.new(choose: ->(_scene) { scout_find("Modern_canal_2019") })
    verifier = FakeVerifier.new(choose: ->(candidates) { candidates.first.image_url.include?("Modern") ? nil : candidates.first.id })

    run_job(commons: PickySearch.new(found: []), scout: scout, verifier: verifier)

    assert @project.reload.scenes.all?(&:ai_suggested?)
  end

  test "the scouts are told which pictures other scenes already show, and two finding the same picture can't both use it" do
    scout = FakeScout.new(choose: ->(scene) { scout_find(scene.position == 2 ? "Find_2" : "Same") })

    run_job(commons: PickySearch.new(found: [ "Tesla 1" ]), scout: scout)

    scenes = @project.reload.scenes.order(:position).to_a
    picked = scenes.first.selected_image.image_url
    calls = scout.calls.sort_by { |call| call[:position] }
    assert_equal 2, calls.first[:position]
    assert calls.all? { |call| call[:used_urls].include?(picked) }
    assert_equal "https://upload.wikimedia.org/Find_2.jpg", scenes[1].selected_image.image_url
    shown = scenes.filter_map { |scene| scene.selected_image&.image_url }
    assert_equal 1, shown.count("https://upload.wikimedia.org/Same.jpg"), "the first scene that found it keeps it"
  end

  test "the scout isn't used when every scene already has a picture" do
    scout = FakeScout.new

    run_job(scout: scout)

    assert_empty scout.calls
  end

  SAME_PICTURE = Class.new do
    def search(_query, limit: 3)
      [ Media::ImageResult.new(provider: "wikimedia_commons", image_url: "https://img.example/same.jpg",
                               page_url: FindSceneImagesJobTest.file_page("same"), credit: "Jane", license: "CC0") ]
    end
  end

  test "a picture is used in only one scene" do
    run_job(commons: SAME_PICTURE.new, planner: FakePlanner.new(subject_type: "historical_event"))

    selected = @project.reload.scenes.filter_map(&:selected_image).reject(&:filler?).map(&:image_url)
    assert_equal [ "https://img.example/same.jpg" ], selected
    assert @project.scenes.drop(1).all?(&:ai_suggested?)
  end

  test "the same picture under two file names and captions is used once (project 48's abdication document)" do
    two_copies = Class.new do
      def search(query, limit: 3)
        number = query[/\d+/]
        [ Media::ImageResult.new(provider: "wikimedia_commons", image_url: "https://img.example/copy-#{number}.jpg",
                                 page_url: FindSceneImagesJobTest.file_page("copy-#{number}"), credit: "Archive", license: "CC0",
                                 description: "Scan #{number} of a document") ]
      end
    end.new
    twins = (2..10).to_h { |n| [ "https://img.example/copy-#{n}.jpg", "https://img.example/copy-1.jpg" ] }

    run_job(commons: two_copies, planner: FakePlanner.new(subject_type: "historical_event"), fingerprint: FakeFingerprint.new(twins))

    shown = @project.reload.scenes.filter_map(&:selected_image).reject(&:filler?)
    assert_equal 1, shown.size
  end

  test "the same photograph uploaded twice, with the same caption, counts as one picture" do
    twins = Class.new do
      def search(query, limit: 3)
        number = query[/\d+/]
        [ Media::ImageResult.new(provider: "wikimedia_commons", image_url: "https://img.example/copy-#{number}.jpg",
                                 page_url: FindSceneImagesJobTest.file_page("copy-#{number}"), credit: "SA-kuva", license: "CC0",
                                 description: "Kollaa, Mestariampuja Simo Häyhä komppaniasta") ]
      end
    end.new

    run_job(commons: twins, planner: FakePlanner.new(subject_type: "historical_event"))

    shown = @project.reload.scenes.filter_map(&:selected_image).reject(&:filler?)
    assert_equal 1, shown.size
  end

  test "a real person's picture may show again, but only five or more scenes apart" do
    run_job(commons: SAME_PICTURE.new)

    positions = @project.reload.scenes.select { |scene| scene.selected_image&.image_url == "https://img.example/same.jpg" }.map(&:position)
    assert_operator positions.size, :>, 1
    assert positions.each_cons(2).all? { |first, second| second - first >= FindSceneImagesJob::PERSON_REUSE_GAP }
  end

  test "a real person's picture shows again only when none of their other pictures fits (project 50)" do
    same_and_fresh = Class.new do
      def search(query, limit: 3)
        number = query[/\d+/]
        [ Media::ImageResult.new(provider: "wikimedia_commons", image_url: "https://img.example/same.jpg",
                                 page_url: FindSceneImagesJobTest.file_page("same"), credit: "Jane", license: "CC0"),
          Media::ImageResult.new(provider: "wikimedia_commons", image_url: "https://img.example/fresh-#{number}.jpg",
                                 page_url: FindSceneImagesJobTest.file_page("fresh-#{number}"), credit: "Bo", license: "CC0") ]
      end
    end

    run_job(commons: same_and_fresh.new)

    shown = @project.reload.scenes.filter_map { |scene| scene.selected_image&.image_url }
    assert_equal 1, shown.count("https://img.example/same.jpg")
    assert_equal shown.uniq, shown
  end

  test "the planner's topic-wide depiction rule is saved and applies to every scene" do
    planner = FakePlanner.new
    planner.define_singleton_method(:call) do |topic:, scenes:, **|
      plans = scenes.to_h do |scene|
        [ scene.position, Ai::ScenePlanner::Plan.new(position: scene.position, visual_intent: "x", subject_type: "historical_event",
            search_queries: [ "Yarmouk #{scene.position}" ], ai_fallback_allowed: true) ]
      end
      Ai::ScenePlanner::Result.new(plans: plans, total_tokens: 700, cost_usd: BigDecimal("0.0001"), topic_depiction: "no_face")
    end

    run_job(planner: planner)

    @project.reload
    assert_equal "no_face", @project.settings["topic_depiction"]
    assert @project.scenes.all? { |scene| scene.depiction == "no_face" }
  end

  test "a storyboard is planned and searched before any voice exists, keeping its own scenes" do
    @track.destroy!
    @project.scenes.create!(position: 1, text: "HMS Calypso reached Corfu.", start_ms: 0, duration_ms: 4_000)
    @project.scenes.create!(position: 2, text: "The family sailed for Brindisi.", start_ms: 4_000, duration_ms: 4_000)
    @project.update!(settings: { "storyboard" => true })
    planner = FakePlanner.new

    run_job(planner: planner)

    scenes = @project.reload.scenes
    assert_equal [ "HMS Calypso reached Corfu.", "The family sailed for Brindisi." ], scenes.map(&:text)
    assert_equal 1, planner.calls
    assert scenes.all? { |scene| scene.selected_image.present? }
  end

  test "a scene showing its catalog picture keeps it: only the others are searched and checked" do
    @track.destroy!
    url = "https://upload.wikimedia.org/calypso.jpg"
    first = @project.scenes.create!(position: 1, text: "HMS Calypso reached Corfu.", start_ms: 0, duration_ms: 4_000,
                                    media_check: "verified")
    first.images.create!(provider: "wikipedia_article", image_url: url, credit: "Archive", license: "Public domain", selected: true)
    @project.scenes.create!(position: 2, text: "The family sailed for Brindisi.", start_ms: 4_000, duration_ms: 4_000)
    @project.update!(settings: { "storyboard" => true, "catalog" => [ { "id" => "m1", "url" => url, "usable" => true } ] })
    commons = CountingSearch.new

    run_job(commons: commons)

    first.reload
    assert_equal [ url ], first.images.map(&:image_url)
    assert first.images.sole.selected?
    assert_equal "verified", first.media_check
    assert_equal [ "Tesla 2" ], commons.queries.uniq
    assert_equal "ai_suggested", @project.scenes.find_by(position: 2).media_check, "searched as before; nothing fit"
  end

  test "searching again keeps the user's uploads and AI images, and a selected one stays selected" do
    run_job
    first, second = @project.scenes.reload.first(2)
    first.images.update_all(selected: false)
    upload = first.images.build(provider: SceneImage::UPLOAD_PROVIDER, credit: "Your upload", license: "Provided by you", selected: true)
    upload.file.attach(io: StringIO.new("\x89PNG".b), filename: "mine.png", content_type: "image/png")
    upload.save!
    ai = second.images.build(provider: SceneImage::AI_PROVIDER, credit: "AI image", license: "AI generated")
    ai.file.attach(io: StringIO.new("\x89PNG".b), filename: "ai.png", content_type: "image/png")
    ai.save!
    old_result = second.images.where.not(provider: SceneImage::AI_PROVIDER).first

    run_job

    assert_equal upload, first.reload.selected_image
    assert first.images.where.not(provider: SceneImage::UPLOAD_PROVIDER).exists?, "new results are kept as alternatives"
    assert second.reload.images.exists?(ai.id)
    assert second.selected_image.present?
    assert_not SceneImage.exists?(old_result.id), "earlier search results are replaced"
  end

  test "the planner's articles are saved on the project and on each scene" do
    planner = FakePlanner.new(articles: [ "Nikola Tesla", "Smiljan" ], beat_articles: { 1 => [ "Smiljan" ] })

    run_job(planner: planner)

    @project.reload
    assert_equal [ "Nikola Tesla", "Smiljan" ], @project.settings["articles"]
    assert_equal [ "Smiljan" ], @project.scenes.first.plan["articles"]
    assert_equal [], @project.scenes.second.plan["articles"]
  end

  test "a scene's own article pictures score above keyword results, and keyword search still runs" do
    own = %w[a b].map { |letter| article_picture("Tesla_birthplace_Smiljan_#{letter}").with(source_article: "Smiljan") }
    articles = FakeArticles.new({ "Smiljan" => own, "Nikola Tesla" => [ article_picture("Tesla_portrait") ] })
    commons = CountingSearch.new
    planner = FakePlanner.new(articles: [ "Nikola Tesla" ], beat_articles: { 1 => [ "Smiljan" ] },
                              queries: [ "Tesla birthplace Smiljan" ])

    run_job(planner: planner, articles: articles, commons: commons)

    scene = @project.reload.scenes.first
    assert_equal own.map(&:image_url), scene.images.where(media_type: "image").order(:id).limit(2).pluck(:image_url)
    assert_equal "Smiljan", scene.selected_image.source_article
    assert_equal [ "Nikola Tesla", "Smiljan" ], articles.calls
    assert_includes commons.queries, "Tesla birthplace Smiljan"
  end

  test "library pictures that share words with a scene join its pool beside the keyword search" do
    portrait = article_picture("Tesla_portrait", description: "Portrait of Nikola Tesla in Croatia")
    commons = CountingSearch.new
    planner = FakePlanner.new(articles: [ "Nikola Tesla" ])

    run_job(planner: planner, articles: FakeArticles.new({ "Nikola Tesla" => [ portrait ] }), commons: commons)

    scene = @project.reload.scenes.first
    urls = scene.images.order(:id).pluck(:image_url)
    assert_includes urls, portrait.image_url
    assert_includes urls, "https://img.example/tesla-1.jpg"
    assert_includes commons.queries, "Tesla 1"
  end

  test "an article's Commons category pictures join its own pictures in the library" do
    archive = article_picture("Smiljan_church_1890").with(provider: "commons_category", source_article: "Smiljan")
    articles = FakeArticles.new({ "Smiljan" => [ article_picture("Smiljan_1") ] })
    planner = FakePlanner.new(beat_articles: { 1 => [ "Smiljan" ] })

    run_job(planner: planner, articles: articles, categories: FakeCategories.new({ "Smiljan" => [ archive ] }))

    urls = @project.reload.scenes.first.images.pluck(:image_url)
    assert_includes urls, "https://upload.wikimedia.org/Smiljan_1.jpg"
    assert_includes urls, archive.image_url
  end

  test "a Commons category that can't be read leaves the article's own pictures" do
    articles = FakeArticles.new({ "Smiljan" => [ article_picture("Smiljan_1") ] })
    planner = FakePlanner.new(beat_articles: { 1 => [ "Smiljan" ] })

    run_job(planner: planner, articles: articles, categories: FakeCategories.new(error: Media::Error.new("wikidata.org responded with 500")))

    assert_includes @project.reload.scenes.first.images.pluck(:image_url), "https://upload.wikimedia.org/Smiljan_1.jpg"
  end

  test "a hook scene looks for footage in its articles' Commons category first" do
    videos = FakeVideoSearch.new(videos: [ video("smiljan") ])
    planner = FakePlanner.new(beat_articles: { 1 => [ "Smiljan" ] })

    run_job(planner: planner, videos: videos, categories: FakeCategories.new(videos: { "Smiljan" => %(deepcategory:"Smiljan") }))

    assert_equal %(deepcategory:"Smiljan"), videos.queries.first
    assert @project.reload.scenes.first.selected_image.video?
  end

  test "category footage must name the article or the scene's subject: a company's category holds its railway (project 50)" do
    trains = video("salmon-bay", title: "Seattle — Freight train moves across the Salmon Bay Bridge")
    videos = FakeVideoSearch.new(videos: [ trains ])
    planner = FakePlanner.new(beat_articles: { 1 => [ "Berkshire Hathaway" ] })

    run_job(planner: planner, videos: videos, categories: FakeCategories.new(videos: { "Berkshire Hathaway" => %(deepcategory:"Berkshire Hathaway") }))

    assert @project.reload.scenes.first.images.none?(&:video?), "no train footage"
  end

  test "a library picture is still used only once per video" do
    portrait = article_picture("Tesla_portrait", description: "Portrait of Nikola Tesla")
    planner = FakePlanner.new(articles: [ "Nikola Tesla" ], queries: [ "Tesla portrait" ], subject_type: "historical_event")

    run_job(planner: planner, articles: FakeArticles.new({ "Nikola Tesla" => [ portrait ] }))

    selected = @project.reload.scenes.filter_map(&:selected_image).map(&:image_url)
    assert_equal 1, selected.count(portrait.image_url)
  end

  test "articles are not fetched when every scene uses AI images" do
    articles = FakeArticles.new
    @project.update!(settings: @project.settings.merge("image_mode" => "ai_all"))

    run_job(planner: FakePlanner.new(articles: [ "Nikola Tesla" ]), articles: articles)

    assert_empty articles.calls
  end

  test "in a video about a revered figure, a picture showing faces is never selected" do
    run_job(planner: FakePlanner.new(topic_depiction: "no_face"), verifier: FakeVerifier.new(faces: true))

    scene = @project.reload.scenes.first
    assert scene.ai_suggested?
    assert scene.selected_image.filler?
    assert_match "shows faces", scene.media_note
  end

  test "a video about a Companion rejects real pictures with faces, even when the planner calls it normal" do
    @project.update!(prompt: "Bilal ibn Rabah: the first muezzin")

    run_job(planner: FakePlanner.new(topic_depiction: "normal"), verifier: FakeVerifier.new(faces: true))

    scene = @project.reload.scenes.first
    assert_equal "no_face", scene.depiction
    assert scene.ai_suggested?
    assert_match "shows faces", scene.media_note
  end

  test "when planning fails on a Companion's video, every scene still hides faces" do
    @project.update!(prompt: "Bilal ibn Rabah: the first muezzin")

    run_job(planner: FakePlanner.new(error: Ai::Error.new("Text generation failed: quota")))

    assert @project.reload.scenes.all? { |scene| scene.depiction == "no_face" }
  end

  test "faces are fine in an ordinary video" do
    run_job(verifier: FakeVerifier.new(faces: true))

    assert_equal "verified", @project.reload.scenes.first.media_check
  end
end
