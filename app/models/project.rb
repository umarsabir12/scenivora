class Project < ApplicationRecord
  TONES = %w[documentary dramatic inspirational casual calm].freeze
  # What to search Wikimedia Commons for as background music, by tone.
  MUSIC_QUERIES = {
    "documentary" => "ambient documentary", "dramatic" => "cinematic dramatic",
    "inspirational" => "inspirational piano", "casual" => "acoustic background",
    "calm" => "calm ambient piano"
  }.freeze
  MAX_INSTRUCTIONS = 1_000
  TARGET_LENGTH_MINUTES = (3..10).freeze
  # Narration speed at 1x, which the script's length is sized with.
  WORDS_PER_MINUTE = 155
  # The most one project may spend on AI providers (its ApiUsage), in dollars (PROJECT_COST_CAP_USD
  # to change it). A paid step that would go over it is skipped and says so (OverBudget). The voice
  # and YouTube details are left out: under a cent, and the video can't be finished without them.
  COST_CAP_USD = BigDecimal(ENV.fetch("PROJECT_COST_CAP_USD", "0.50"))
  # What a queued step will cost, held back while it runs so a batch of them can't overshoot the cap.
  # Measured (docs/COSTS.md): an AI image and its check about $0.0026, twice that when it's remade; the
  # opening clip $0.0625 with its prompt and check; a thumbnail is one image (up to $0.013 on OpenAI).
  STEP_ESTIMATES_USD = { ai_image: "0.006", opening_clip: "0.07", thumbnail: "0.02" }.transform_values { |usd| BigDecimal(usd) }.freeze
  SCENES_APPROVED_STATUSES = %w[scenes_ready media_ready rendering rendered].freeze
  MEDIA_READY_STATUSES = %w[media_ready rendering rendered].freeze

  # A paid step skipped because the project reached COST_CAP_USD. An Ai::Error, so the jobs' own
  # failure paths refund its credits and show the message.
  class OverBudget < Ai::Error; end

  belongs_to :user
  has_many :scripts, -> { order(:version) }, dependent: :destroy, inverse_of: :project
  has_many :api_usages, dependent: :destroy
  has_many :audio_tracks, dependent: :destroy
  has_many :credit_transactions, dependent: :nullify
  has_many :scenes, -> { order(:position) }, dependent: :destroy
  has_one :voice_track, -> { voice }, class_name: "AudioTrack", dependent: :destroy, inverse_of: :project
  has_one :music_track, -> { music }, class_name: "AudioTrack", dependent: :destroy, inverse_of: :project
  has_one_attached :video
  has_one_attached :thumbnail
  # The optional AI thumbnail made with the storyboard (16:9, no text), kept apart from the frame
  # the render grabs as `thumbnail`. Not named ai_thumbnail: that's the setting for whether to make it.
  has_one_attached :ai_thumbnail_image
  # One picture per cast member and look, so they keep their face from scene to scene (CastPictures).
  has_many_attached :cast_pictures

  enum :status, {
    draft: "draft",
    script_ready: "script_ready",
    voice_ready: "voice_ready",
    scenes_ready: "scenes_ready",
    media_ready: "media_ready",
    rendering: "rendering",
    rendered: "rendered"
  }, default: "draft", validate: true

  before_validation :default_title_from_prompt

  TITLE_MAX = 120
  validates :title, presence: true, length: { maximum: TITLE_MAX }
  validates :prompt, presence: true, length: { maximum: 2_000 }
  validates :tone, inclusion: { in: TONES }
  validates :instructions, length: { maximum: MAX_INSTRUCTIONS }
  validates :target_length_minutes, numericality: { only_integer: true, in: TARGET_LENGTH_MINUTES }, unless: :short?
  validates :target_length_minutes, numericality: { equal_to: 1 }, if: :short?
  validates :yt_title, length: { maximum: Ai::MetadataGenerator::MAX_TITLE }
  validates :yt_description, length: { maximum: 5_000 }
  validates :yt_category, inclusion: { in: Ai::MetadataGenerator::CATEGORIES }, allow_blank: true
  validate :yt_tags_fit_youtube
  validate :prompt_has_real_words, if: :will_save_change_to_prompt?

  def latest_script
    scripts.last
  end

  # The picture for this project's card: the first scene's chosen picture, skipping mood filler
  # footage unless that's all there is. Clips with no still of their own are skipped: the card would
  # show the look's sample picture in their place.
  def cover_image
    chosen = scenes.filter_map(&:selected_image).select { |image| !image.video? || image.poster.attached? || image.poster_url.present? }
    chosen.find { |image| !image.filler? } || chosen.first
  end

  def next_script_version
    (scripts.maximum(:version) || 0) + 1
  end

  IMAGE_MODES = %w[real_first ai_all].freeze

  # "real_first" (default): checked real pictures, AI suggested where none fits. "ai_all": AI for every scene.
  def image_mode
    settings["image_mode"].presence_in(IMAGE_MODES) || "real_first"
  end

  def image_mode=(mode)
    self.settings = settings.merge("image_mode" => mode.presence_in(IMAGE_MODES) || "real_first")
  end

  # A long video of real pictures gathers them before its script is written (PictureCatalog).
  def media_first?
    !short? && image_mode == "real_first" && !board?
  end

  # The kind of video (VideoType): how its script is built. Documentary for projects from before types.
  def video_type
    VideoType.find(settings["video_type"]) || VideoType.all.first
  end

  def video_type=(key)
    self.settings = settings.merge("video_type" => (VideoType.find(key) || VideoType.all.first).key)
  end

  # The look of this video's AI images, picked when it's made and changeable on the storyboard: one
  # of Ai::ImageGenerator::LOOKS, or "custom" for the user's own style (custom_look) when there is one.
  def ai_look
    settings["ai_look"].presence_in(look_options.keys) || "photo"
  end

  def ai_look=(look)
    looks = [ *Ai::ImageGenerator::LOOKS.keys, Ai::ImageGenerator::CUSTOM_LOOK, BOARD_LOOK ]
    self.settings = settings.merge("ai_look" => look.presence_in(looks) || "photo")
  end

  # A teaching board: every scene is drawn in code as the narration speaks (Board::Storyboard,
  # RenderVideoJob), like a maths teacher at a blackboard, instead of pictures. No picture search, AI
  # images or opening clip.
  BOARD_LOOK = "board".freeze

  def board?
    ai_look == BOARD_LOOK
  end

  # The look of an AI image made for this video: a board video's own picture (a remake, the
  # thumbnail) is a whiteboard sketch.
  def image_look
    board? ? "whiteboard" : ai_look
  end

  # The user's own style, in words (at most Ai::ImageGenerator::MAX_CUSTOM_STYLE characters).
  def custom_look
    settings["custom_look"].presence
  end

  def custom_look=(text)
    self.settings = settings.merge("custom_look" => text.to_s.squish.first(Ai::ImageGenerator::MAX_CUSTOM_STYLE).presence)
  end

  # How the pictures should look ("cold and wintry, pale light"), kept apart from the story notes
  # (instructions) so it never reaches the research or the narration: project 40's "bright, warm
  # daylight" for its opening became the script's first words. Goes into AI image prompts only.
  def look_notes
    settings["look_notes"].presence
  end

  def look_notes=(text)
    self.settings = settings.merge("look_notes" => text.to_s.squish.first(MAX_LOOK_NOTES).presence)
  end

  MAX_LOOK_NOTES = 300

  # How the story's period looks, written from the research for the AI pictures (Ai::PeriodLook).
  def period_look
    settings["period_look"].presence
  end

  # How the real people the AI pictures show look, written from the research (Ai::CastNotes):
  # [{ "name", "also_called", "looks" }], or none.
  def cast
    Array(settings["cast"])
  end

  # The Islamic depiction rule, decided in code from the prompt, instructions and research facts, so it
  # holds when the AI planner misses it or planning fails (FindSceneImagesJob then goes on with no
  # topic rule). "no_figure" when they name a prophet, "no_face" for the Sahaba, the Ahl al-Bayt and the awliya,
  # else "normal". Scene#depiction takes the strictest rule; hiding too much is acceptable, showing a
  # face that must be hidden is not. The names are full forms (or carry an honorific such as Hazrat),
  # so "Omar Sharif" or "Muhammad Ali" stay normal. Spellings vary a lot ("Khalid Bin Walid", "Khalid
  # ibn al-Walid", "Hamza ibn Abdul-Muttalib"), so NAME_LINK takes any of ibn, bin and al- between names.
  PROPHET_NAMES = 'muhammad|mohammed|muhammed|mohammad|isa|jesus|musa|moses|ibrahim|abraham|nuh|noah|yusuf|joseph|yunus|
                   jonah|sulayman|sulaiman|solomon|dawud|daud|david|adam|idris|hud|salih|lut|ismail|ishmael|ishaq|isaac|
                   yaqub|jacob|ayyub|job|zakariya|zakariyya|yahya|ilyas|harun|aaron|shuayb|shoaib'.freeze
  NAME_LINK = '(?:[\s-]+(?:ibnu?l?|bin|b\.)?[\s-]*(?:a[lrsz]|el|ul)?[\s-]?)'.freeze
  # A prophet's story told without "Prophet" or (AS): "Story of Musa and Pharaoh", "Yusuf and his
  # brothers", "Noah's Ark". A bare name isn't enough ("Mansa Musa", "Ibrahim Lodi", "Harun al-Rashid"),
  # so the name comes with its story, or alone after "story/life of" with no surname following.
  ARABIC_PROPHETS = 'musa|yusuf|isa|ibrahim|nuh|yunus|sulayman|sulaiman|dawud|daud|idris|hud|salih|lut|ismail|ishaq|yaqub|
                     ayyub|zakariy?ya|yahya|ilyas|harun|shu[\'’]?ayb|shoaib'.freeze
  PROPHET_STORIES = ('\b(?:musa|moses)\s+(?:and|vs\.?|versus)\s+(?:the\s+)?(?:pharaoh|fir[\'’]?a?wn|fir[\'’]?aun)\b|
                     \b(?:pharaoh|fir[\'’]?a?wn|fir[\'’]?aun)\s+and\s+(?:musa|moses)\b|
                     \b(?:yusuf|joseph)\s+and\s+(?:his\s+brothers|zulaikh?a|zulekha)\b|
                     \b(?:nuh|noah)[\'’]?s?\s+ark\b|\bark\s+of\s+(?:nuh|noah)\b|\b(?:yunus|jonah)\s+and\s+the\s+(?:whale|big\s+fish|fish)\b|
                     \b(?:ibrahim|abraham)\s+and\s+(?:nimrod|namrud|the\s+fire|the\s+idols)\b|
                     \b(?:sulayman|sulaiman|solomon)\s+and\s+(?:the\s+queen\s+of\s+sheba|bilqis)\b|
                     \b(?:dawud|daud|david)\s+and\s+(?:goliath|jalut)\b|\b(?:isa|jesus)\s+(?:ibn|son\s+of)\s+(?:maryam|mary)\b|
                     \bstor(?:y|ies)\s+of\s+the\s+prophets\b|\bqasas\s+al-?anbiya\b|
                     \b(?:story|life|tale)\s+of\s+(?:' + ARABIC_PROPHETS + ')\b(?=\s*(?:\z|[,.:;!?]|(?:and|in|the|from|to|with)\b))').freeze
  # The Islamic saints (awliya), whose faces stay hidden like the Sahaba's: the words for them, or
  # their full names. Christian saints and Islamic scholars (Imam Abu Hanifa) are shown normally.
  AWLIYA = ('\b(?:awliya|auliya|aulia|wali\s?ullah|wali\s+allah|sufi\s+saints?|
            abd(?:ul|[\s-]*al)?[\s-]*qa+dir' + NAME_LINK + '?(?:jilani|gilani|jeelani)|ghous(?:-?e|\s+al)?[\s-]*a[az]a+m|
            data\s+ganj\s+ba[kx]h?sh|(?:ali\s+)?hujwiri|m[ou][ei]{1,2}n(?:uddin|[\s-]ud[\s-]din)\s+chishti|khwaja\s+gh?ar[ie]e?b\s+nawaz|
            nizam(?:uddin|[\s-]ud[\s-]din)\s+auliya|baba\s+farid|farid(?:uddin|[\s-]ud[\s-]din)\s+ganj[\s-]?shakar|
            baha(?:uddin|[\s-]ud[\s-]din)\s+zakariy?y?a|(?:lal\s+)?shahbaz\s+qalandar|sultan\s+bahu|bulleh?\s+shah|
            shah\s+abdul\s+latif(?:\s+bhittai)?|(?:jalal(?:uddin|[\s-]ud[\s-]din|\s+al-din)\s+)?rumi|
            shams(?:\s+of\s+|-?e-?|\s+al-?|\s+)tabri?zi?|rabi[a\'’]+h?\s+(?:al-?)?basri|junaid\s+(?:al-?)?baghdadi|
            bayazid\s+bastami|hasan\s+(?:al-?)?basri|qutb(?:uddin|[\s-]ud[\s-]din)\s+bakhtiyar\s+kaki|mansur\s+al-?hallaj|
            ibn\s+(?:al-?)?arabi|ahmad\s+sirhindi|mujaddid\s+alf\s+sani)\b').freeze
  PROPHET = /ﷺ|\(\s*(?:s\.?\s?a\.?\s?w\.?\s?s?\.?|p\.?\s?b\.?\s?u\.?\s?h\.?|a\.?\s?s\.?)\s*\)|
             \b(?:the\s+prophet|messenger\s+of\s+(?:allah|god)|rasul\s?ullah|pbuh|peace\s+be\s+upon\s+him|sallallahu|
             alayhi\s+(?:wa\s+)?sallam|alayhis?\s+salam)\b|
             \b(?:prophet|nabi|hazrat|hadrat|sayyiduna|sayyidina)\s+(?:#{PROPHET_NAMES})\b|#{PROPHET_STORIES}/ix
  REVERED = /\(\s*r\.?\s?a\.?\s*\)|
             \b(?:sahab(?:a|ah|i)|companions?\s+of\s+the\s+prophet|ahl\s+al-?bayt|rashidun|rightly[-\s]guided\s+caliphs?|
             hazrat|hadrat|sayyiduna|sayyidina|sayyidatuna|
             (?:radiyallahu|radhiyallahu|radhiallahu|radiallahu|radi\s+allahu|razi\s+allahu)\s*an(?:hu|ha|hum)|
             may\s+allah\s+be\s+pleased\s+with|
             abu[\s-]?bakr|abubakar|(?:umar|omar)#{NAME_LINK}khattab|(?:umar|omar)#{NAME_LINK}fa?r(?:u+|o+)q|(?:caliph|khalifa)\s+(?:umar|omar)|
             (?:uthman|usman|osman)#{NAME_LINK}affan|(?:caliph|khalifa)\s+(?:uthman|usman|osman)|ali#{NAME_LINK}ab[iu]\s+talib|
             (?:caliph|khalifa|imam)\s+ali|bilal#{NAME_LINK}rabah|bilal\s+al-?habashi|first\s+muezzin|khalid#{NAME_LINK}walid|
             hamzah?#{NAME_LINK}abd(?:ul|[\s-]*al)?[\s-]*muttalib|
             khadijah?\s+bint\s+khuwa[iy]lid|a[iy][e]?shah?\s+bint\s+ab[iu]\s+bakr|fatimah?\s+(?:al-?|az-?)?zahra|fatimah?\s+bint\s+muhammad|
             (?:hass?an|hus+(?:a|ay|ai|ey|e)i?n)\s+(?:ibn|bin)\s+ali|imam\s+(?:hass?an|hus+(?:a|ay|ai|ey|e)i?n)|
             salman#{NAME_LINK}fa?risi?|abu\s+hura[iy]rah?|
             sa['’]?a?d#{NAME_LINK}ab[iu]\s+waqq?as|zuba[iy]r#{NAME_LINK}awwam|talhah?#{NAME_LINK}uba[iy]dullah|
             abu\s+uba[iy]dah?|abdullah#{NAME_LINK}mas['’]?u+d|mu['’]?a(?:dh|z)#{NAME_LINK}jabal|ammar#{NAME_LINK}yasir|
             mus['’]?ab#{NAME_LINK}umai?y?r|za[iy]d#{NAME_LINK}harithah?|abu\s+(?:dharr?|zarr?))\b|#{AWLIYA}/ix

  def required_depiction
    text = [ prompt, instructions, *Array(settings.dig("research", "facts")) ].join(" ")
    return "no_figure" if text.match?(PROPHET)
    return "no_face" if text.match?(REVERED)

    "normal"
  end

  # The looks this video's AI images can use, as { key => label }: every look, plus its own style.
  def look_options
    looks = Ai::ImageGenerator::LOOKS.merge(BOARD_LOOK => "Teaching board")
    custom_look ? looks.merge(Ai::ImageGenerator::CUSTOM_LOOK => "Your own style") : looks
  end

  # Paid in credits when made (AI images aren't an option: every scene with no fitting real picture
  # gets one while credits last):
  #   the opening clip: every video, long or Short, opens on a 5-second AI clip made on HOOK_ENGINE_KEY,
  #     in a look the app picks (ai_hook_look). A choice on the form until 2026-12-01.
  #   ai_thumbnail:   whether to make an AI thumbnail; asked for on Publish, once the title is written
  HOOK_LOOK = "illustration".freeze
  # Every opening clip is 5 seconds, a quick hook: FastWan makes only 5-second clips.
  HOOK_MAX_SECONDS = 5
  # Scene 1's narration ends this much before the clip does, so the voice never outlasts it and the
  # render never holds its last frame (StoryboardScenes splits a longer first paragraph).
  HOOK_MARGIN_MS = 500

  # The longest scene 1's narration may run, so it fits the opening clip with HOOK_MARGIN_MS to spare.
  def first_scene_max_ms
    HOOK_MAX_SECONDS * 1000 - HOOK_MARGIN_MS
  end
  # FastWan 2.2 on DeepInfra ("deepinfra-fastwan-2-2"): $0.0225 a clip at 720p, the engine to go back to
  # once the DeepInfra account has a balance (2026-12-04 it had none, so no clip was made). Meanwhile
  # MiniMax H3 Lite on Runware at HOOK_QUALITY: list $0.125 for 5 seconds, $0.0625 on its promotion.
  # Wan 3.0 cost $1.00 a clip once its discount ended (projects 44 to 48).
  HOOK_ENGINE_KEY = "runware-minimax-h3-lite".freeze
  # The cheapest quality worth showing, when the engine offers it; else 720p or the nearest above.
  HOOK_QUALITY = "480p".freeze
  # Scenes run about 10 seconds, so a video has about 6 a minute. The estimate's most AI images:
  # one for every scene, if no real picture fits any of them.
  SCENES_PER_MINUTE = 6

  def self.most_ai_images(minutes, short: false)
    short ? SHORT_SCENES : minutes.to_i * SCENES_PER_MINUTE
  end

  # What an AI image for every scene costs at this length, when the video has no real pictures.
  # A balance below it would leave scenes with no picture, and a storyboard that can't be approved.
  def all_ai_credits
    image_mode == "ai_all" && !board? ? self.class.most_ai_images(target_length_minutes, short: short?) * CreditPricing.ai_image : 0
  end

  # The Video studio engine for the opening clip (every video has one).
  def ai_hook
    CreationModels.find_video(HOOK_ENGINE_KEY)
  end

  # The opening clip's look, picked by the app: a drawn video's own look; a painted look when scene 1
  # is about a real person, so the clip can't pass as real footage of them; the user's own style when
  # the video has one; else a cinematic one.
  def ai_hook_look
    return image_look if board?
    return ai_look if Ai::ImageGenerator::DRAWN_LOOKS.include?(ai_look)
    return HOOK_LOOK if scenes.first&.real_person?
    return ai_look if ai_look == Ai::ImageGenerator::CUSTOM_LOOK

    "cinematic"
  end

  def ai_thumbnail?
    settings["ai_thumbnail"] == true
  end

  def ai_thumbnail=(wanted)
    self.settings = settings.merge("ai_thumbnail" => ActiveModel::Type::Boolean.new.cast(wanted) == true)
  end

  # A hook clip's length and quality on its engine: long enough to cover a scene of this length (up
  # to HOOK_MAX_SECONDS, a scene's usual length), at 720p or the nearest the engine offers.
  def self.hook_format(engine, scene_seconds = HOOK_MAX_SECONDS)
    wanted = scene_seconds.clamp(1, HOOK_MAX_SECONDS)
    seconds = engine.durations.find { |length| length >= wanted } || engine.durations.max
    quality = [ HOOK_QUALITY, "720p" ].find { |q| engine.qualities.include?(q) } ||
              engine.qualities.find { |q| q.to_i >= 720 } || engine.qualities.last
    [ seconds, quality, seconds * engine.credits_per_second.to_h.fetch(quality, 0) ]
  end

  # Charges for and queues the opening clip for scene 1, the engine's shortest length that covers the
  # scene's narration with HOOK_MARGIN_MS to spare, at most HOOK_MAX_SECONDS (the storyboard shows its
  # progress from settings["hook"]). Returns a note when it was skipped, else nil. A scene about a
  # revered religious figure gets no clip.
  def start_ai_hook!
    engine = ai_hook or return
    first = scenes.first or return
    return if settings.dig("hook", "status") == "generating"
    return "No opening clip: the opening scene involves a revered figure." unless first.depiction == "normal"

    seconds, quality, credits = self.class.hook_format(engine, ((first.duration_ms + HOOK_MARGIN_MS) / 1000.0).ceil)
    reserve_budget!(:opening_clip, "The opening clip")
    user.charge_credits!(credits, reason: "ai_hook", project: self)
    merge_settings!({ "hook" => { "status" => "generating", "credits" => credits } })
    GenerateHookJob.perform_later(self, engine.key, seconds, quality, credits)
    nil
  rescue User::InsufficientCredits
    "No opening clip: not enough credits."
  rescue OverBudget => e
    e.message
  end

  # Charges for and queues the AI thumbnail (progress in settings["thumbnail"]). Returns a note when
  # it was skipped, else nil.
  def start_ai_thumbnail!
    return unless ai_thumbnail?

    credits = CreditPricing.ai_image
    reserve_budget!(:thumbnail, "The AI thumbnail")
    user.charge_credits!(credits, reason: "ai_thumbnail", project: self)
    merge_settings!({ "thumbnail" => { "status" => "generating" } })
    GenerateThumbnailJob.perform_later(self, credits)
    nil
  rescue User::InsufficientCredits
    "No AI thumbnail: not enough credits."
  rescue OverBudget => e
    e.message
  end

  # Captions are burned into the video unless the user turned them off.
  def captions_enabled?
    settings["captions"] != false
  end

  # In a storyboard project the steps run storyboard (script_ready) -> approved (scenes_ready) ->
  # voice confirmed (voice_ready) -> music (media_ready). Older projects ran script -> voice -> scenes.
  STORYBOARD_APPROVED_STATUSES = %w[scenes_ready voice_ready media_ready rendering rendered].freeze
  VOICE_CONFIRMED_STATUSES = %w[voice_ready media_ready rendering rendered].freeze

  def scenes_approved?
    SCENES_APPROVED_STATUSES.include?(status)
  end

  def storyboard_approved?
    storyboard? ? STORYBOARD_APPROVED_STATUSES.include?(status) : scenes_approved?
  end

  # Music and render open once the storyboard's voice is confirmed (older projects: once scenes are approved).
  def music_available?
    storyboard? ? VOICE_CONFIRMED_STATUSES.include?(status) : scenes_approved?
  end

  def media_approved?
    MEDIA_READY_STATUSES.include?(status)
  end

  # A storyboard gets its voice once approved. In older projects any status past draft has a
  # script, so the Voice step stays reachable in later steps too.
  def voice_available?
    storyboard? ? storyboard_approved? : !draft?
  end

  # A storyboard's narration is voiced one paragraph at a time, so each scene takes its part's
  # measured time. A paragraph split into several scenes (a long one, or an opening cut to fit the
  # opening clip) shares its part: each scene starts when its first word is spoken
  # (Captions::WordTimings). Project 56's split opening left 23 scenes for 22 parts, and scaling the
  # estimates put its pictures up to 3 seconds off their sentences. Only when the scenes' words aren't
  # the voice's are the estimated times scaled to the voice's length.
  def time_scenes_from_voice!
    track = voice_track
    timings = Array(track&.timings)
    list = scenes.reload.to_a
    return if list.empty? || track&.duration_ms.to_i.zero?

    transaction do
      if timings.size == list.size
        list.zip(timings).each { |scene, timing| scene.update!(start_ms: timing["start_ms"], duration_ms: timing["end_ms"] - timing["start_ms"]) }
      elsif (starts = scene_starts_from_words(track, list))
        list.each_with_index do |scene, index|
          ends = index == list.size - 1 ? track.duration_ms : starts[index + 1]
          scene.update!(start_ms: starts[index], duration_ms: [ ends - starts[index], 1 ].max)
        end
      else
        scale = track.duration_ms.to_f / list.sum(&:duration_ms)
        start_ms = 0
        list.each_with_index do |scene, index|
          duration = index == list.size - 1 ? track.duration_ms - start_ms : (scene.duration_ms * scale).round
          scene.update!(start_ms: start_ms, duration_ms: duration)
          start_ms += duration
        end
      end
    end
  end

  # After a storyboard edit: the script follows the scenes, scene times are estimated again, and the
  # voice (now out of date) must be made again, so the project goes back to the storyboard step.
  def storyboard_changed!
    texts = scenes.reload.map(&:text)
    transaction do
      latest_script.update!(body: StoryboardScenes.script_for(texts))
      start_ms = 0
      scenes.each.with_index(1) do |scene, position|
        duration = StoryboardScenes.estimated_ms(scene.text)
        scene.update!(position: position, start_ms: start_ms, duration_ms: duration)
        start_ms += duration
      end
      voice_track&.update!(confirmed_at: nil)
      update!(status: :script_ready) if storyboard_approved?
    end
  end

  # Made with "Create video": the scenes are laid out from the script, before the voice.
  def storyboard?
    settings["storyboard"] == true
  end

  # The narration's numbers (years, ages, counts) that no research fact or uncertain item holds:
  # ones the script writer, or an edit, added without a source. Empty without research.
  def numbers_not_in_research
    research = settings["research"]
    return [] unless research.is_a?(Hash)

    known = Ai::FactChecker.numbers_in((Array(research["facts"]) + Array(research["uncertain"])).join(" "))
    Ai::FactChecker.numbers_in(scenes.map(&:text).join(" ")) - known
  end

  PRODUCTION_STEPS = %w[writing pictures ai_images].freeze

  def production_step
    settings.dig("production", "step")
  end

  # True while "Create video" is still researching, writing or finding pictures.
  def producing?
    PRODUCTION_STEPS.include?(production_step)
  end

  FINISH_STEPS = %w[voice music render].freeze

  # True while "Finish my video" is making the voice, picking music or rendering (FinishVideoJob).
  def finishing?
    FINISH_STEPS.include?(settings.dig("finish", "step"))
  end

  # Confirms the ready voice: the scenes take their times from it, and music and render open.
  def confirm_voice!
    voice_track.update!(confirmed_at: Time.current)
    time_scenes_from_voice!
    voice_ready! unless music_available?
  end

  # Starts "Create video" (or a rewrite of the whole storyboard). No-op while a run is in progress. The
  # check is under a row lock: a double click on Create video once started two runs. resume: true after
  # a failed run goes on with that run, so the steps it finished (the script) aren't made and paid again.
  def start_production!(resume: false)
    started = with_lock do
      next false if producing?

      previous = settings["production_run"].to_h
      current = resume && production_step == "failed" && previous["id"] ? previous : { "id" => SecureRandom.hex(8) }
      update!(status: :draft, settings: settings.merge("production" => { "step" => "writing" }, "production_run" => current))
      current["id"]
    end
    ProduceVideoJob.perform_later(self, started) if started
  end

  STOPPED_AFTER = 2.minutes
  STOPPED = "The work stopped part-way (the app was restarted). Try again: what was done is kept.".freeze

  # A worker that dies mid-job (a restart, a crash) leaves its job failed, never run again, so its step
  # would show as running for ever and the busy guards would lock the project. Called by the pages:
  # each step with no live job (JobQueue) and no change for STOPPED_AFTER gets the failure its job would
  # have written, credits for AI work given back once, so the page offers Try again.
  def recover_stopped_work!
    scenes.select(&:ai_generating?).each do |scene|
      scene.stop_ai_image!(STOPPED) if scene.updated_at < STOPPED_AFTER.ago && !JobQueue.live_for?(scene)
    end
    return unless (working? || settings.dig("hook", "status") == "generating") && updated_at < STOPPED_AFTER.ago
    return if JobQueue.live_for?(self)

    with_lock do
      changes = {}
      changes["production"] = { "step" => "failed", "error" => STOPPED } if producing?
      changes["finish"] = { "step" => "failed", "error" => STOPPED } if finishing?
      if settings.dig("hook", "status") == "generating"
        user.grant_credits!(settings.dig("hook", "credits").to_i, reason: "ai_hook_refund", project: self) if settings.dig("hook", "credits").to_i.positive?
        changes["hook"] = { "status" => "failed", "error" => "it stopped part-way" }
      end
      attributes = rendering? ? { status: video.attached? ? :rendered : :media_ready, render_error: STOPPED } : {}
      update!(settings: settings.merge(changes), **attributes)
    end
  end

  # True while the app is making or changing the video itself (Create video, Finish my video, a
  # render): edits to the storyboard and its pictures wait, or the run would mix old and new.
  def working?
    producing? || finishing? || rendering?
  end

  # working?, or an AI image or the opening clip still being made: Rewrite and Approve wait for these too.
  def busy?
    working? || scenes.any?(&:ai_generating?) || settings.dig("hook", "status") == "generating"
  end

  # Why an action has to wait, for the page; nil when nothing is running.
  def busy_message
    return "Wait until the storyboard is ready." if producing?
    return "Wait until your video is finished." if finishing? || rendering?

    "Wait until the AI images and the opening clip still being made are ready." if busy?
  end

  # Merges keys into the latest saved settings (and removes any in `remove`) under a row lock. Jobs
  # run side by side (hook, thumbnail, AI images, metadata), each holding its own copy of the
  # project; writing back a whole stale copy once put a finished thumbnail back to "generating".
  def merge_settings!(changes = {}, remove: [], **attributes)
    with_lock { update!(settings: settings.except(*remove).merge(changes), **attributes) }
  end

  # Runs the block and records how long it took, in seconds, as settings["timings"][step] (added up
  # with add: true, for steps that run once per scene), so slow steps show in Admin > Projects.
  # Returns the block's value; a failed step is timed too.
  def time_step!(step, add: false)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
  ensure
    seconds = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1)
    with_lock do
      timings = settings["timings"].is_a?(Hash) ? settings["timings"] : {}
      update!(settings: settings.merge("timings" => timings.merge(step => (add ? timings[step].to_f : 0) + seconds)))
    end
  end

  def target_word_count
    short? ? (SHORT_MAX_SECONDS / 60.0 * words_per_minute).round : target_length_minutes * words_per_minute
  end

  # A Short: a vertical 9:16 video whose script decides its length, up to SHORT_MAX_SECONDS, under
  # YouTube's 3 minutes (Shorts were limited to 60 seconds before October 2024, and here to 50 until
  # 2026-12-01). target_word_count is then its most, not its aim. Picked on New project as
  # the video format ("short" or "long"; the length "short" works too), and kept as settings["format"]
  # with target_length_minutes 1.
  SHORT = "short".freeze
  SHORT_MAX_SECONDS = 170
  # A Short changes picture about every 6 seconds (StoryboardScenes::SHORT_WORDS_PER_PIECE), not 10:
  # viewers swipe away from a slow one. The estimate's most AI images for a Short of the longest length.
  SHORT_SCENES = 30

  def short?
    settings["format"] == SHORT
  end

  def video_format
    short? ? SHORT : "long"
  end

  def video_format=(value)
    self.settings = settings.merge("format" => (SHORT if value.to_s == SHORT)).compact
    self[:target_length_minutes] = 1 if short?
  end

  def target_length_minutes=(value)
    return self.video_format = SHORT if value.to_s == SHORT

    super(short? ? 1 : value)
  end

  # What the video is, in a few words: "Short" or "~6 min".
  def length_label
    short? ? "Short" : "~#{target_length_minutes} min"
  end

  # The rendered frame: 1080x1920 for a Short, else 1920x1080.
  def frame_size
    short? ? { width: 1080, height: 1920 } : { width: Media::Ffmpeg::VIDEO_WIDTH, height: Media::Ffmpeg::VIDEO_HEIGHT }
  end

  # The shape an AI picture or clip is made in.
  def ai_shape
    short? ? "portrait" : "landscape"
  end

  # The reading speed of the narration.
  def words_per_minute
    WORDS_PER_MINUTE
  end

  # The speed a new narration starts at: Shorts read faster.
  def default_voice_speed
    short? ? Ai::SpeechGenerator::SHORT_SPEED : Ai::SpeechGenerator::LONG_SPEED
  end

  # What the project has spent on AI providers so far, in dollars.
  def spent_usd
    api_usages.sum(:cost_usd)
  end

  # Estimates for the paid steps queued and not finished yet.
  def committed_usd
    images = scenes.where(ai_status: "generating").count * STEP_ESTIMATES_USD[:ai_image]
    clip = settings.dig("hook", "status") == "generating" ? STEP_ESTIMATES_USD[:opening_clip] : 0
    thumbnail = settings.dig("thumbnail", "status") == "generating" ? STEP_ESTIMATES_USD[:thumbnail] : 0
    images + clip + thumbnail
  end

  # Before queuing a paid step (a key of STEP_ESTIMATES_USD): raises OverBudget when what's spent,
  # what's queued and this step's estimate would pass the cap.
  def reserve_budget!(step, what)
    return if spent_usd + committed_usd + STEP_ESTIMATES_USD.fetch(step) <= COST_CAP_USD

    raise OverBudget, over_budget_message(what)
  end

  # Before a paid step runs: raises OverBudget once the project has spent its cap.
  def check_budget!(what)
    raise OverBudget, over_budget_message(what) if spent_usd >= COST_CAP_USD
  end

  def over_budget_message(what)
    format("%s skipped: this video has spent $%.2f of its $%.2f limit.", what, spent_usd, COST_CAP_USD)
  end

  # Words the voice says wrong => how to spell them for it (Pronunciations).
  def pronunciations
    settings["pronounce"].is_a?(Hash) ? settings["pronounce"] : {}
  end

  # The narrator picked on New project, or nil to use the video type's (VideoType#voice).
  def voice_name
    Ai::SpeechGenerator.current_voice(settings["voice_name"])
  end

  def voice_name=(name)
    self.settings = settings.merge("voice_name" => name.presence_in(Ai::SpeechGenerator::VOICES.keys))
  end

  # The voice that narrates. The voice picked in the storyboard's Voice pop-up comes first, then an older project's track, then
  # the video type's.
  def narrator
    voice_name || Ai::SpeechGenerator.current_voice(voice_track&.voice_name) || video_type.voice
  end

  # A storyboard project whose narrator was changed (on Render, after a render) since its narration
  # was made: the next render makes the narration again first (FinishVideoJob#narrate).
  def voice_change_pending?
    storyboard? && voice_track&.ready? && voice_track.voice_name != narrator
  end

  # The narration must be made again before the next render: a new narrator, or a script or
  # pronunciation change since it was made.
  def narration_outdated?
    voice_change_pending? || (storyboard? && voice_track&.ready? && voice_track.stale_for?(latest_script))
  end

  # Why Publish can't open yet: a video rendered before the storyboard changed is out of date.
  def render_needed_message
    return "You changed the storyboard after rendering, so the video is out of date. Render again (free)." if video.attached?

    "Render the video first."
  end

  private
    # Each scene's start: its part's start for a scene opening a part, else when its first word is
    # spoken. nil when the scenes' words aren't the voice's (the script changed since).
    def scene_starts_from_words(track, list)
      words = Captions::WordTimings.new(track, latest_script).words
      return unless list.flat_map { |scene| scene.text.to_s.split } == words.map(&:text)

      # The index of each part's first word => the part's start.
      part_starts = {}
      track.timings.inject(0) do |index, part|
        part_starts[index] = part["start_ms"].to_i
        index + part["text"].to_s.split.size
      end
      index = 0
      list.map.with_index do |scene, position|
        start = position.zero? ? 0 : part_starts.fetch(index) { words[index].start_ms }
        index += scene.text.to_s.split.size
        start
      end
    end

    # Hand-edited YouTube tags: YouTube refuses an upload whose tags have < or >, or run over 500
    # characters in all (the old pipeline's _sanitize_tags). Youtube::Uploader cleans them again.
    def yt_tags_fit_youtube
      tags = Array(yt_tags)
      errors.add(:yt_tags, "can't contain < or >") if tags.any? { |tag| tag.to_s.match?(/[<>]/) }
      errors.add(:yt_tags, "must be #{Youtube::Uploader::MAX_TAGS_TOTAL} characters or fewer in all") if tags.sum { |tag| tag.to_s.length } > Youtube::Uploader::MAX_TAGS_TOTAL
    end

    # Random letters as a topic started a whole paid run about nothing (TopicText).
    def prompt_has_real_words
      errors.add(:prompt, TopicText::MESSAGE) if prompt.present? && !TopicText.real?(prompt)
    end

    def default_title_from_prompt
      # The whole brief when it fits (most do); a longer one is cut at a word, not mid-word.
      self.title = prompt.to_s.squish.truncate(TITLE_MAX, separator: " ", omission: "…") if title.blank?
    end
end
