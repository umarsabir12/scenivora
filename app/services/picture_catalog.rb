# "Media first" for a long video: before its script is written, the pictures and clips of the research's
# Wikipedia articles are gathered and each looked at once (Ai::MediaCatalog), and kept as
# settings["catalog"]. The script is written toward them (ScriptWriter), and once the storyboard exists
# each scene gets the catalog picture that shows it (Ai::ShotPlanner), the strongest ones in the opening.
# Scenes left without one go through the usual search (FindSceneImagesJob), then AI. Written after
# script-first videos left a third or more of their scenes to AI (project 45: 10 of 17), because the
# script asked for moments nobody has a picture of.
class PictureCatalog
  # Enough to cover a 10-minute video several times over; about 25 cents per thousand to look at.
  MAX_PICTURES = 240
  MAX_CLIPS = 12
  CLIPS_PER_ARTICLE = 3
  # A catalog lives in the project's settings, so its texts are kept short.
  MAX_DESCRIPTION = 200
  MAX_CATEGORIES = 8

  def initialize(articles: FindSceneImagesJob::CachedArticleImages.new, cataloger: Ai::MediaCatalog.new,
                 videos: Media::CommonsVideoSearch.new, planner: Ai::ShotPlanner.new)
    @articles = articles
    @cataloger = cataloger
    @videos = videos
    @planner = planner
  end

  # Catalogs the research articles' pictures and clips, once per research ("Make again" from the same
  # brief keeps it). Without research, or when the catalog fails, the video is made as before: script
  # first, pictures searched for after, and no older catalog is left for the script to write toward.
  def build(project)
    research = project.settings["research"].is_a?(Hash) ? project.settings["research"] : {}
    return if research["key"].present? && project.settings["catalog_key"] == research["key"] && project.settings["catalog"].present?

    project.merge_settings!(remove: %w[catalog catalog_key])
    articles = Array(research["articles"]).compact_blank.map(&:squish).uniq
    items = articles.any? ? clips(articles) + pictures(articles) : []
    return if items.empty?

    result = @cataloger.call(topic: project.prompt, items: items)
    project.api_usages.create!(provider: Ai::MediaCatalog::PROVIDER, operation: "media_catalog", units: result.total_tokens,
                               cost_usd: result.cost_usd)
    project.merge_settings!({ "catalog" => result.entries.map { |entry| to_settings(entry) }, "catalog_key" => research["key"] }.compact)
    Rails.logger.info("Catalog for project #{project.id}: #{result.entries.count(&:usable)} usable of #{items.size}, " \
                      "#{result.failed.size} not described")
  rescue Ai::OutOfCredits
    raise
  rescue Ai::Error => e
    Rails.logger.warn("Picture catalog failed for project #{project.id}: #{e.message}; pictures will be searched per scene")
    nil
  end

  # Gives each storyboard scene the catalog picture or clip that shows it, with the planner's other
  # picks as alternatives. Scenes with no exact match are left for the search, then an AI image.
  def assign(project)
    catalog = Array(project.settings["catalog"])
    return if catalog.none? { |picture| picture["usable"] }

    scenes = project.scenes.order(:position).to_a
    opening = scenes.count { |scene| scene.start_ms < ScriptWriter::OPENING_SECONDS * 1000 }
    # Any scene may be left for an AI image: told "0 AI images", the planner gave project 56's 23 scenes
    # a picture each, 9 of them of something else (another battle, a later king, Arabic maps).
    result = @planner.call(paragraphs: scenes.map(&:text), catalog: catalog, max_ai_images: scenes.size, opening: opening)
    project.api_usages.create!(provider: Ai::TextGenerator::PROVIDER, operation: "shot_plan", units: result.total_tokens,
                               cost_usd: result.cost_usd)
    scenes.zip(result.shots).each { |scene, shot| use(scene, shot.pictures) if shot&.pictures.present? }
  rescue Ai::OutOfCredits
    raise
  rescue Ai::Error => e
    Rails.logger.warn("Shot plan failed for project #{project.id}: #{e.message}; pictures will be searched per scene")
    nil
  end

  private
    # The articles' pictures, taking turns between articles so one big Commons category can't crowd
    # out the others. Drawings, maps and the like are left out, as in the scene search.
    def pictures(articles)
      @articles.prefetch(articles)
      lists = Media::ArticleLibrary.build(articles, fetcher: @articles).by_article.values
                                   .map { |items| items.reject { |item| Media::CandidateScore.not_real?(item) } }
      turns = lists.flat_map { |items| items.each_with_index.map { |item, turn| [ turn, item ] } }
      turns.each_with_index.sort_by { |(turn, _), index| [ turn, index ] }.map { |(_, item), _| item }.first(MAX_PICTURES)
    end

    # Footage filed in each article's Commons category. A category reaches its subcategories, so a
    # clip's title must share a word with the article: project 50's Berkshire Hathaway category held
    # freight trains.
    def clips(articles)
      found = []
      articles.each do |article|
        break if found.size >= MAX_CLIPS

        query = @articles.video_query(article) or next
        found += @videos.search(query, limit: CLIPS_PER_ARTICLE * 3).select { |video| related?(video.title, article) }
                        .reject { |video| found.any? { |other| other.video_url == video.video_url } }.first(CLIPS_PER_ARTICLE)
      rescue Media::Error => e
        Rails.logger.warn("Clips of #{article.inspect} could not be searched: #{e.message}")
      end
      found.first(MAX_CLIPS)
    end

    def related?(title, article)
      stems = ->(text) { text.to_s.downcase.scan(/[[:alpha:]]{4,}/).reject { |word| Scene::STOPWORDS.include?(word) }.map { |word| word.first(5) } }
      stems.call(title).intersect?(stems.call(article))
    end

    def to_settings(entry)
      item = entry.item
      categories = Array(item.categories).first(MAX_CATEGORIES).presence
      shared = { "id" => entry.id, "shows" => entry.shows, "people" => entry.people, "year" => entry.year, "kind" => entry.kind,
                 "usable" => entry.usable, "provider" => item.provider, "page_url" => item.page_url, "credit" => item.credit,
                 "license" => item.license, "description" => item.description.to_s.squish.first(MAX_DESCRIPTION).presence,
                 "taken_on" => item.taken_on, "categories" => categories }
      media = if entry.video?
        { "media_type" => "video", "url" => item.video_url, "poster_url" => item.poster_url, "duration_ms" => item.duration_ms }
      else
        { "media_type" => "image", "url" => item.image_url, "source_article" => item.source_article }
      end
      shared.merge(media).compact
    end

    # The first picture is shown; the others wait in the scene's swap panel. A scene with the user's own
    # upload or AI image keeps it.
    def use(scene, pictures)
      return if scene.selected_image&.stored_file?

      SceneImage.transaction do
        pictures.each_with_index { |picture, index| scene.images.create!(image_attributes(picture, scene).merge(selected: index.zero?)) }
        scene.update!(media_check: "verified", media_note: "From the video's picture catalog: #{pictures.first["shows"]}", search_error: nil)
      end
    end

    def image_attributes(picture, scene)
      attributes = { provider: picture["provider"], image_url: picture["url"], page_url: picture["page_url"], credit: picture["credit"],
                     license: picture["license"], description: picture["description"], taken_on: picture["taken_on"],
                     categories: picture["categories"] }
      return attributes.merge(source_article: picture["source_article"]) unless picture["media_type"] == "video"

      attributes.merge(media_type: "video", poster_url: picture["poster_url"], duration_ms: picture["duration_ms"],
                       clip_start_ms: SceneImage.default_clip_start(picture["duration_ms"], scene.duration_ms))
    end
end
