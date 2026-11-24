require "tmpdir"

# One shot of a Film: what happens, how long it runs, its engine (the film's unless picked), where
# its takes start from, and its takes (video creations). A take is a draft (the cheapest engine at
# 480p, to check the motion) or final (the shot's engine at the film's quality). The take in the
# film is the one the user starred, or else the newest finished final take, or else draft.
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

  belongs_to :film, inverse_of: :shots
  belongs_to :take, class_name: "Creation", optional: true
  has_many :takes, -> { where(kind: "video").order(:created_at) }, class_name: "Creation", inverse_of: :film_shot
  # Replacing the start picture keeps the old file: it may be the user's upload.
  has_one_attached :start_image, dependent: false

  validates :prompt, length: { maximum: Creation::MAX_VIDEO_PROMPT }
  validates :start_source, inclusion: { in: START_SOURCES }, allow_nil: true
  validate :known_engine
  validate :offered_duration
  validate :start_image_file
  before_validation -> { self.position ||= (film.shots.maximum(:position) || 0) + 1 }, on: :create
  before_validation -> { self.model_key = model_key.presence }
  before_validation -> { self.duration = nearest_duration(duration) if engine }, if: :model_key_changed?

  def number
    film.shots.index(self).to_i + 1
  end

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

  # The engine and options a draft or final take is made with: the nearest length the engine
  # offers, and for a final take the film's quality (or the engine's nearest).
  def take_settings(draft: false)
    model = draft ? draft_engine : engine
    quality = draft ? DRAFT_QUALITY : nearest_quality(model, film.resolution)
    options = film.options.merge("duration" => nearest_duration(duration, model), "resolution" => quality,
                                 "sound" => film.sound? && model.audio == true, "draft" => draft)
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
