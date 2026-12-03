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
  # Narration speed at 1x, measured on real voice tracks (2026-11-25): most voices read about 155 words
  # a minute; Coral read 170 (one track, which came out 2:31 for a 3-minute target at 150). The
  # script is sized for the voice that will read it (words_per_minute).
  WORDS_PER_MINUTE = 155
  VOICE_WORDS_PER_MINUTE = { "coral" => 170 }.freeze
  SCENES_APPROVED_STATUSES = %w[scenes_ready media_ready rendering rendered].freeze
  MEDIA_READY_STATUSES = %w[media_ready rendering rendered].freeze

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

  validates :title, presence: true, length: { maximum: 120 }
  validates :prompt, presence: true, length: { maximum: 2_000 }
  validates :tone, inclusion: { in: TONES }
  validates :instructions, length: { maximum: MAX_INSTRUCTIONS }
  validates :target_length_minutes, numericality: { only_integer: true, in: TARGET_LENGTH_MINUTES }, unless: :short?
  validates :target_length_minutes, numericality: { equal_to: 1 }, if: :short?
  validates :yt_title, length: { maximum: Ai::MetadataGenerator::MAX_TITLE }
  validates :yt_description, length: { maximum: 5_000 }
  validates :yt_category, inclusion: { in: Ai::MetadataGenerator::CATEGORIES }, allow_blank: true
  validate :yt_tags_fit_youtube

  def latest_script
    scripts.last
  end

  # The picture for this project's card: the first scene's chosen picture, skipping mood filler
  # footage unless that's all there is.
  def cover_image
    chosen = scenes.filter_map(&:selected_image)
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
    self.settings = settings.merge("ai_look" => look.presence_in([ *Ai::ImageGenerator::LOOKS.keys, Ai::ImageGenerator::CUSTOM_LOOK ]) || "photo")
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

  # The Islamic depiction rule, decided in code from the prompt, instructions and research facts, so it
  # holds when the AI planner misses it or planning fails (FindSceneImagesJob then goes on with no
  # topic rule). "no_figure" when they name a prophet, "no_face" for the Sahaba and the Ahl al-Bayt,
  # else "normal". Scene#depiction takes the strictest rule; hiding too much is acceptable, showing a
  # face that must be hidden is not. The names are full forms, so "Omar Sharif" or "Muhammad Ali" stay
  # normal.
  PROPHET = /ﷺ|\b(?:the\s+prophet|messenger\s+of\s+(?:allah|god)|rasul\s?ullah|pbuh|peace\s+be\s+upon\s+him|sallallahu|
              alayhi\s+(?:wa\s+)?sallam|alayhis?\s+salam)\b|
              \bprophet\s+(?:muhammad|mohammed|muhammed|isa|jesus|musa|moses|ibrahim|abraham|nuh|noah|yusuf|joseph|yunus|
              jonah|sulayman|solomon|dawud|david|adam|idris|hud|salih|lut|ismail|ishmael|ishaq|isaac|yaqub|jacob|ayyub|job|
              zakariya|yahya|ilyas|harun|aaron|shuayb)\b/ix
  REVERED = /\b(?:sahab(?:a|ah|i)|companions?\s+of\s+the\s+prophet|ahl\s+al-?bayt|rashidun|rightly[-\s]guided\s+caliphs?|
               (?:radiyallahu|radhiallahu|radi\s+allahu)\s+an(?:hu|ha|hum)|abu\s+bakr|umar\s+(?:ibn|bin)\s+al-?khattab|
               umar\s+al-?faruq|caliph\s+umar|uthman\s+(?:ibn|bin)\s+affan|caliph\s+uthman|ali\s+(?:ibn|bin)\s+abi\s+talib|
               caliph\s+ali|bilal\s+(?:ibn|bin)\s+rabah|khalid\s+(?:ibn|bin)\s+al-?walid|hamza\s+(?:ibn|bin)\s+abd\s+al-?muttalib|
               khadijah?\s+bint\s+khuwaylid|aisha\s+bint\s+abi\s+bakr|fatimah?\s+(?:al-?zahra|bint\s+muhammad)|
               hasan\s+(?:ibn|bin)\s+ali|hus(?:a|ay)i?n\s+(?:ibn|bin)\s+ali|salman\s+al-?farsi|abu\s+hurayr?a|
               sa['’]?d\s+(?:ibn|bin)\s+abi\s+waqqas|zubayr\s+(?:ibn|bin)\s+al-?awwam|talha\s+(?:ibn|bin)\s+ubaydullah|
               abu\s+ubaydah?|abdullah\s+(?:ibn|bin)\s+mas['’]?ud|mu['’]?adh\s+(?:ibn|bin)\s+jabal|ammar\s+(?:ibn|bin)\s+yasir|
               mus['’]?ab\s+(?:ibn|bin)\s+umayr|zayd\s+(?:ibn|bin)\s+harithah?|abu\s+dharr)\b/ix

  def required_depiction
    text = [ prompt, instructions, *Array(settings.dig("research", "facts")) ].join(" ")
    return "no_figure" if text.match?(PROPHET)
    return "no_face" if text.match?(REVERED)

    "normal"
  end

  # The looks this video's AI images can use, as { key => label }: every look, plus its own style.
  def look_options
    custom_look ? Ai::ImageGenerator::LOOKS.merge(Ai::ImageGenerator::CUSTOM_LOOK => "Your own style") : Ai::ImageGenerator::LOOKS
  end

  # Paid in credits when made (AI images aren't an option: every scene with no fitting real picture
  # gets one while credits last):
  #   the opening clip: every video, long or Short, opens on an AI clip made on HOOK_ENGINE_KEY, as long
  #     as scene 1's narration (5 or 10 s), in a look the app picks (ai_hook_look). A choice on the form
  #     until 2026-12-01.
  #   ai_thumbnail:   whether to make an AI thumbnail; asked for on Publish, once the title is written
  HOOK_LOOK = "illustration".freeze
  HOOK_MAX_SECONDS = 10
  # Scene 1's narration ends this much before the clip does, so the voice never outlasts it and the
  # render never holds its last frame (StoryboardScenes splits a longer first paragraph).
  HOOK_MARGIN_MS = 500
  # A Short's opening clip is 5 seconds (about $0.10): its first scene is kept under 4.5 s of narration,
  # a quick hook, where a long video's may run to 9.5 s on a 10-second clip.
  SHORT_HOOK_SECONDS = 5

  # The longest scene 1's narration may run, so it fits the opening clip with HOOK_MARGIN_MS to spare.
  def first_scene_max_ms
    (short? ? SHORT_HOOK_SECONDS : HOOK_MAX_SECONDS) * 1000 - HOOK_MARGIN_MS
  end
  # Draft (MiniMax H3 Lite, 768p): about $0.02 a second against Wan 3.0's $0.10, which made every
  # opening clip cost $1.00 once Runware's Wan discount ended (projects 44 to 48).
  HOOK_ENGINE_KEY = "runware-minimax-h3-lite".freeze
  # Scenes run about 10 seconds, so a video has about 6 a minute. The estimate's most AI images:
  # one for every scene, if no real picture fits any of them.
  SCENES_PER_MINUTE = 6

  def self.most_ai_images(minutes, short: false)
    short ? SHORT_SCENES : minutes.to_i * SCENES_PER_MINUTE
  end

  # What an AI image for every scene costs at this length, when the video has no real pictures.
  # A balance below it would leave scenes with no picture, and a storyboard that can't be approved.
  def all_ai_credits
    image_mode == "ai_all" ? self.class.most_ai_images(target_length_minutes, short: short?) * CreditPricing.ai_image : 0
  end

  # The Video studio engine for the opening clip (every video has one).
  def ai_hook
    CreationModels.find("video", HOOK_ENGINE_KEY)
  end

  # The opening clip's look, picked by the app: a drawn video's own look; a painted look when scene 1
  # is about a real person, so the clip can't pass as real footage of them; else a cinematic one.
  def ai_hook_look
    return ai_look if Ai::ImageGenerator::DRAWN_LOOKS.include?(ai_look)
    return HOOK_LOOK if scenes.first&.real_person?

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
    quality = engine.qualities.include?("720p") ? "720p" : (engine.qualities.find { |q| q.to_i >= 720 } || engine.qualities.last)
    [ seconds, quality, seconds * engine.credits_per_second.to_h.fetch(quality, 0) ]
  end

  # Charges for and queues the opening clip for scene 1, the engine's shortest length that covers the
  # scene's narration with HOOK_MARGIN_MS to spare, at most HOOK_MAX_SECONDS (the storyboard shows its
  # progress from settings["hook"]). Returns a note when it was skipped, else nil. A scene about a
  # revered religious figure gets no clip.
  def start_ai_hook!
    engine = ai_hook or return
    first = scenes.first or return
    return "No opening clip: the opening scene involves a revered figure." unless first.depiction == "normal"

    seconds, quality, credits = self.class.hook_format(engine, ((first.duration_ms + HOOK_MARGIN_MS) / 1000.0).ceil)
    user.charge_credits!(credits, reason: "ai_hook", project: self)
    merge_settings!({ "hook" => { "status" => "generating", "credits" => credits } })
    GenerateHookJob.perform_later(self, engine.key, seconds, quality, credits)
    nil
  rescue User::InsufficientCredits
    "No opening clip: not enough credits."
  end

  # Charges for and queues the AI thumbnail (progress in settings["thumbnail"]). Returns a note when
  # it was skipped, else nil.
  def start_ai_thumbnail!
    return unless ai_thumbnail?

    credits = CreditPricing.ai_image
    user.charge_credits!(credits, reason: "ai_thumbnail", project: self)
    merge_settings!({ "thumbnail" => { "status" => "generating" } })
    GenerateThumbnailJob.perform_later(self, credits)
    nil
  rescue User::InsufficientCredits
    "No AI thumbnail: not enough credits."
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

  # A storyboard's narration is voiced one paragraph (scene) at a time, so each scene takes its part's
  # measured time. If the parts don't match the scenes one to one (a scene too long for one voice
  # call), the estimated times are scaled to the voice's length instead.
  def time_scenes_from_voice!
    track = voice_track
    timings = Array(track&.timings)
    list = scenes.reload.to_a
    return if list.empty? || track&.duration_ms.to_i.zero?

    transaction do
      if timings.size == list.size
        list.zip(timings).each { |scene, timing| scene.update!(start_ms: timing["start_ms"], duration_ms: timing["end_ms"] - timing["start_ms"]) }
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
  # check is under a row lock: a double click on Create video once started two runs.
  def start_production!
    started = with_lock do
      next false if producing?

      run = SecureRandom.hex(8)
      update!(status: :draft, settings: settings.merge("production" => { "step" => "writing" }, "production_run" => { "id" => run }))
      run
    end
    ProduceVideoJob.perform_later(self, started) if started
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

  # The reading speed of the voice that will narrate.
  def words_per_minute
    VOICE_WORDS_PER_MINUTE.fetch(narrator, WORDS_PER_MINUTE)
  end

  # The narrator picked on New project, or nil to use the video type's (VideoType#voice).
  def voice_name
    settings["voice_name"].presence_in(Ai::SpeechGenerator::VOICES.keys)
  end

  def voice_name=(name)
    self.settings = settings.merge("voice_name" => name.presence_in(Ai::SpeechGenerator::VOICES.keys))
  end

  # The voice that narrates. The voice picked in the storyboard's Voice pop-up comes first, then an older project's track, then
  # the video type's.
  def narrator
    voice_name || voice_track&.voice_name || video_type.voice
  end

  # Why Publish can't open yet: a video rendered before the storyboard changed is out of date.
  def render_needed_message
    return "You changed the storyboard after rendering, so the video is out of date. Render again (free)." if video.attached?

    "Render the video first."
  end

  private
    # Hand-edited YouTube tags: YouTube refuses an upload whose tags have < or >, or run over 500
    # characters in all (the old pipeline's _sanitize_tags). Youtube::Uploader cleans them again.
    def yt_tags_fit_youtube
      tags = Array(yt_tags)
      errors.add(:yt_tags, "can't contain < or >") if tags.any? { |tag| tag.to_s.match?(/[<>]/) }
      errors.add(:yt_tags, "must be #{Youtube::Uploader::MAX_TAGS_TOTAL} characters or fewer in all") if tags.sum { |tag| tag.to_s.length } > Youtube::Uploader::MAX_TAGS_TOTAL
    end

    def default_title_from_prompt
      self.title = prompt.to_s.squish.truncate(80) if title.blank?
    end
end
