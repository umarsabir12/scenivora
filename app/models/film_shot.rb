require "tmpdir"

# One shot of a Film: its narration (what the voice says, optional) and scene (`prompt`: what the
# camera shows; AI Enhance can write it from the narration), how long it runs, its engine, look, quality and sound (a new shot
# copies the shot before, so the cuts match unless the user changes one), where its takes start from,
# and its takes (video creations). A take is a test clip (`draft`: the cheapest engine at 480p, to
# check the motion) or final (the shot's engine at its quality). The take in the film is the one the
# user starred, or else the newest finished final take, or else a test clip.
class FilmShot < ApplicationRecord
  DRAFT_MODEL_KEY = "runware-minimax-h3-lite".freeze
  DRAFT_QUALITY = "480p".freeze
  # image: start_image (uploaded or generated). previous: the last frame of the shot before.
  START_SOURCES = %w[image previous].freeze
  # The description's quick words: shot size, camera move and light, as the phrase each adds.
  CHIPS = {
    "Wide" => "wide shot", "Close-up" => "close-up", "Over the shoulder" => "over-the-shoulder shot", "Aerial" => "aerial view",
    "Push-in" => "the camera slowly pushes in", "Tracking" => "the camera tracks alongside", "Pan" => "a slow pan",
    "Static" => "a still, locked-off camera", "Dawn" => "at dawn", "Golden hour" => "in golden-hour light", "Night" => "at night"
  }.freeze
  KEYFRAME_SIZES = { "landscape" => "1536x1024", "portrait" => "1024x1536", "square" => "1024x1024" }.freeze
  # What each shot picks for itself (in options); the shape is the film's.
  SETTINGS = %w[style resolution sound].freeze
  MAX_NARRATION = 600
  MAX_TITLE = 60
  LABEL_WORDS = 5

  belongs_to :film, inverse_of: :shots
  belongs_to :take, class_name: "Creation", optional: true
  has_many :takes, -> { where(kind: "video").order(:created_at) }, class_name: "Creation", inverse_of: :film_shot
  # Replacing the start picture keeps the old file: it may be the user's upload.
  has_one_attached :start_image, dependent: false

  validates :prompt, length: { maximum: Creation::MAX_VIDEO_PROMPT }
  validates :narration, length: { maximum: MAX_NARRATION }
  validates :title, length: { maximum: MAX_TITLE }
  validates :start_source, inclusion: { in: START_SOURCES }, allow_nil: true
  validate :known_engine
  validate :offered_duration
  validate :start_image_file
  validate :known_settings
  before_validation :copy_settings, on: :create
  before_validation -> { self.position ||= (film.shots.maximum(:position) || 0) + 1 }, on: :create
  before_validation -> { self.model_key = model_key.presence }
  before_validation :fit_engine, if: :model_key_changed?
  before_validation -> { self.options = options.merge("sound" => ActiveModel::Type::Boolean.new.cast(options["sound"]) != false) }, if: -> { options.key?("sound") }

  def number
    film.shots.index(self).to_i + 1
  end

  # The shot's name in the filmstrip: its title, else the scene's (or narration's) first words.
  def label
    return title if title.present?

    words = (prompt.presence || narration).to_s.squish.split.first(LABEL_WORDS).join(" ").sub(/[,.;:!?]+\z/, "")
    words.presence || "Shot #{number}"
  end

  # The take in the film is a final take, not a test clip.
  def final? = chosen_take.present? && !chosen_take.draft?

  def previous
    film.shots.take_while { |shot| shot != self }.last
  end

  # The engine final takes use: the shot's own, or the film's.
  def engine
    model_key ? CreationModels.find("video", model_key) : film.model
  end

  def draft_engine
    CreationModels.find("video", DRAFT_MODEL_KEY)
  end

  # Shots made before these moved to the shot fall back to the film's.
  def style = options["style"].presence || film.style
  def resolution = options["resolution"].presence || film.resolution
  def sound? = options.key?("sound") ? options["sound"] != false : film.sound?

  def settings
    { "style" => style, "resolution" => resolution, "sound" => sound? }
  end

  # About how long the narration takes to say, at the pace project scripts are written for.
  def spoken_seconds
    (narration.split.size * 60.0 / Project::WORDS_PER_MINUTE).ceil
  end

  # When the narration runs past the clip: what to do about it (a longer length the engine offers, or
  # splitting the line over two shots), for the narration's hint. Nil when it fits.
  def narration_advice
    return if spoken_seconds <= duration

    fits = engine.durations.find { |seconds| seconds >= spoken_seconds }
    fits ? "Pick #{fits} s under Length." : "Split it across two shots (the longest clip is #{engine.durations.max} s)."
  end

  def chosen_take
    finished = takes.select { |creation| creation.ready? && creation.file.attached? }
    picked = take if finished.include?(take)
    picked || finished.reject(&:draft?).last || finished.last
  end

  def starts_from_previous? = start_source == "previous" && previous.present?
  def starts_from_image? = start_source == "image" && start_image.attached?

  # A shot that starts where the one before ends needs a finished take of that shot first.
  def waiting_on_previous?
    starts_from_previous? && previous.chosen_take.nil?
  end

  def making_take?
    takes.any? { |creation| creation.pending? || creation.processing? }
  end

  def making_keyframe? = keyframe_status == "pending"

  # The engine and options a test clip (draft) or final take is made with: the film's shape, the
  # shot's look, the nearest length the engine offers, and for a final take the shot's quality.
  def take_settings(draft: false)
    model = draft ? draft_engine : engine
    quality = draft ? DRAFT_QUALITY : nearest_quality(model, resolution)
    options = film.options.merge(settings).merge("duration" => nearest_duration(duration, model), "resolution" => quality,
                                                 "sound" => sound? && model.audio == true, "draft" => draft)
    [ model, options ]
  end

  def credits(draft: false)
    model, options = take_settings(draft: draft)
    CreationModels.credits_for(model, prompt, options)
  end

  def nearest_duration(seconds, model = engine)
    model.durations.find { |length| length >= seconds.to_i } || model.durations.max
  end

  # Swaps places with the shot before (-1) or after (+1).
  def move!(step)
    neighbour = film.shots[film.shots.index(self) + step] if film.shots.index(self) + step >= 0
    return unless neighbour

    transaction do
      mine = position
      update_columns(position: neighbour.position)
      neighbour.update_columns(position: mine)
    end
  end

  # The attributes Creation.start! makes this shot's next take with, starting from the start
  # picture, or the last frame of the previous shot's take (cut with ffmpeg, free).
  def take_attributes(draft: false, ffmpeg: Media::Ffmpeg.new)
    model, options = take_settings(draft: draft)
    attributes = { kind: "video", film_shot: self, model_key: model.key, prompt: prompt, options: options }
    if starts_from_previous?
      attributes[:input_image] = last_frame_of(previous.chosen_take, ffmpeg) if previous.chosen_take
    elsif starts_from_image?
      attributes[:input_image] = start_image.blob
    end
    attributes
  end

  # Charges for an AI start picture of the description in the film's look and shape, and queues it.
  # Raises User::InsufficientCredits when the balance is too low.
  def generate_keyframe!
    credits = CreditPricing.ai_image
    transaction do
      film.user.charge_credits!(credits, reason: "film_keyframe")
      update!(keyframe_status: "pending", keyframe_error: nil)
    end
    GenerateShotKeyframeJob.perform_later(self, credits)
  end

  private
    # A new shot starts as the shot before it (engine, look, quality, sound, length), or the film's
    # defaults for the first one.
    def copy_settings
      before = film.shots.where.not(id: nil).last
      self.model_key ||= before&.engine&.key || film.model_key
      self.options = (before ? before.settings : film.options.slice(*SETTINGS)).merge(options.to_h)
      self.duration ||= before&.duration || engine.durations.first
    end

    # A new engine may not offer the shot's length or quality: each moves to the nearest it does.
    def fit_engine
      return unless engine

      self.duration = nearest_duration(duration)
      self.options = options.merge("resolution" => nearest_quality(engine, resolution)) if options["resolution"]
    end

    def nearest_quality(model, quality)
      return quality if model.qualities.include?(quality)

      model.qualities.find { |offered| offered.to_i >= quality.to_i } || model.qualities.last
    end

    def last_frame_of(creation, ffmpeg)
      Dir.mktmpdir("film-shot-#{id}") do |dir|
        frame = File.join(dir, "last-frame.jpg")
        creation.file.open { |clip| ffmpeg.last_frame(clip.path, frame) }
        ActiveStorage::Blob.create_and_upload!(io: File.open(frame, "rb"), filename: "shot-#{id}-start.jpg", content_type: "image/jpeg")
      end
    end

    def known_settings
      errors.add(:base, "Choose a look") unless Creation::IMAGE_STYLES.key?(style)
      errors.add(:base, "This engine doesn't make #{resolution} clips") if engine && engine.qualities.exclude?(resolution)
    end

    def known_engine
      errors.add(:model_key, "isn't offered for Video studio") if model_key && !CreationModels.find("video", model_key)
    end

    def start_image_file
      return unless attachment_changes["start_image"] && start_image.attached?

      errors.add(:base, "The start picture must be a JPEG, PNG or WebP") unless Creation::START_IMAGE_TYPES.include?(start_image.content_type)
      errors.add(:base, "The start picture must be under 10 MB") if start_image.byte_size > Creation::MAX_START_IMAGE_BYTES
    end

    def offered_duration
      return unless film&.model && engine

      errors.add(:base, "This engine doesn't make #{duration}-second clips") unless engine.durations.include?(duration)
    end
end
