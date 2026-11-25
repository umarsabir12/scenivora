# Video studio's "Direct multiple clips": an ordered list of shots, each made as its own AI clip
# (a take), then joined into one film. The film sets the title and shape; each shot picks its engine,
# look, quality and sound (copied from the shot before, so the cuts match unless changed; `model_key`
# and `options` here are the first shot's defaults). Takes are charged as Video studio clips; joining
# them is free (ffmpeg).
class Film < ApplicationRecord
  MAX_TITLE = 80
  MAX_SHOTS = 20
  UNTITLED = "Untitled film".freeze
  # A new film starts on Balanced (Wan 3.0): a film is many clips, and FLUX's price per second adds up
  # fast (6 shots of 5 s: about 1,020 credits). Any engine can still be picked.
  DEFAULT_MODEL_KEY = "runware-wan-3".freeze
  DEFAULT_OPTIONS = { "style" => "cinematic", "shape" => "landscape", "resolution" => "720p", "sound" => true }.freeze

  belongs_to :user
  has_many :shots, -> { order(:position) }, class_name: "FilmShot", dependent: :destroy, inverse_of: :film
  has_one_attached :file

  # draft: being directed. joining: the takes are being joined. ready: file is the joined film.
  enum :status, { draft: "draft", joining: "joining", ready: "ready", failed: "failed" }, validate: true

  validates :title, presence: true, length: { maximum: MAX_TITLE }
  validate :known_settings
  before_validation :normalize_options

  scope :recent, -> { order(updated_at: :desc) }

  def self.start!(user)
    model = CreationModels.find("video", DEFAULT_MODEL_KEY) || CreationModels.for("video").first
    user.films.create!(title: UNTITLED, model_key: model.key, options: DEFAULT_OPTIONS).tap do |film|
      film.shots.create!(duration: model.durations.first)
    end
  end

  # "Direct multiple clips" opens the user's newest film nobody has touched yet, so repeated clicks
  # don't pile up empty "Untitled film"s; only when there's none is a new one made.
  def self.open_for(user)
    user.films.draft.where(title: UNTITLED).recent.includes(shots: [ :takes, :start_image_attachment ]).find(&:untouched?) || start!(user)
  end

  # Nothing typed, picked or made: the untitled film it was when it was opened.
  def untouched?
    draft? && title == UNTITLED && shots.all? { |shot| shot.prompt.blank? && shot.narration.blank? && shot.takes.empty? && !shot.start_image.attached? }
  end

  # Shots whose take in the film is only a draft (FilmShot::DRAFT_QUALITY), so the joined film would
  # carry them at draft quality.
  def draft_shots
    shots.select { |shot| shot.chosen_take&.draft? }
  end

  # Puts the shots in the order of these ids (the filmstrip's drag and drop); ids not in the film
  # are ignored, and shots left out keep their place after the others.
  def reorder!(ids)
    ordered = ids.map(&:to_i).filter_map { |id| shots.find { |shot| shot.id == id } }
    (ordered + (shots.to_a - ordered)).each_with_index { |shot, index| shot.update_columns(position: index + 1) }
    shots.reset
  end

  # "Finals for all": the shots without a final take that can have one made now, and those that
  # must wait (they carry on from a shot before that has no final take yet, so their start frame
  # would come from a test clip). Shots with no scene, or with a take being made, are left out.
  def finals_plan
    missing = shots.reject { |shot| shot.final? || shot.prompt.blank? || shot.making_take? }
    waiting = missing.select { |shot| shot.starts_from_previous? && !shot.previous.final? }
    [ missing - waiting, waiting ]
  end

  # Credits for a final take of every shot, for the settings' estimate.
  def credits_for_all_final
    shots.sum(&:credits)
  end

  def model
    CreationModels.find("video", model_key)
  end

  def style = options["style"]
  def shape = options["shape"]
  def resolution = options["resolution"]
  def sound? = options["sound"] != false

  # The options a take of `seconds` is made with.
  def take_options(seconds)
    options.merge("duration" => seconds)
  end

  # [width, height] the film is joined at: its shape at the best quality among the chosen takes (a
  # 720p take and a 1080p take join at 1080p), in even sizes ffmpeg can encode.
  def frame_size
    lines = shots.filter_map { |shot| shot.chosen_take&.resolution.to_i }.max
    lines = resolution.to_i if lines.to_i.zero?
    wide = (lines * 16 / 9.0 / 2).round * 2
    { "portrait" => [ lines, wide ], "square" => [ lines, lines ] }.fetch(shape, [ wide, lines ])
  end

  def seconds = shots.sum(&:duration)

  # Credits for one take of every shot that has none yet.
  def credits_to_finish
    shots.reject(&:chosen_take).sum(&:credits)
  end

  def joinable?
    shots.any? && shots.all?(&:chosen_take) && !joining?
  end

  # The title and the shape, the two things every shot shares. Takes already made stay as they are.
  def change_settings!(title: nil, shape: nil)
    update(title: title.nil? ? self.title : title.strip, options: shape ? options.merge("shape" => shape) : options)
  end

  private
    # The form sends strings; store the sound switch as true or false.
    def normalize_options
      self.options = options.merge("sound" => ActiveModel::Type::Boolean.new.cast(options.fetch("sound", true)) != false)
    end

    def known_settings
      return errors.add(:model_key, "isn't offered for Video studio") unless model

      errors.add(:base, "Choose a look") unless Creation::IMAGE_STYLES.key?(style)
      errors.add(:base, "Choose a shape") unless Creation::VIDEO_SHAPES.key?(shape)
    end
end
