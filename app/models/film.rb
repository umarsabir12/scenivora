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
  # Film Agent (Video studio's third tab): the lengths a planned film can be, in seconds, and the one
  # the form starts on (a film of AI clips costs per second: 5 minutes is thousands of credits).
  AGENT_LENGTHS = [ 30, 60, 120, 300 ].freeze
  AGENT_DEFAULT_LENGTH = 60
  # A planned film of 5 minutes in 5-10 s clips needs more shots than one directed by hand.
  AGENT_MAX_SHOTS = 60
  MAX_BRIEF = 2_000
  # Characters the agent may cast in one film.
  AGENT_MAX_CHARACTERS = 4
  # The agent's steps, shown on the film's page. planned: the shots are written; their takes are made
  # from the film's page (the agent making them itself comes next).
  AGENT_STEPS = %w[planning planned failed].freeze

  belongs_to :user
  has_many :shots, -> { order(:position) }, class_name: "FilmShot", dependent: :destroy, inverse_of: :film
  has_one_attached :file

  # draft: being directed. joining: the takes are being joined. ready: file is the joined film.
  enum :status, { draft: "draft", joining: "joining", ready: "ready", failed: "failed" }, validate: true

  validates :title, presence: true, length: { maximum: MAX_TITLE }
  validates :brief, length: { maximum: MAX_BRIEF }
  validate :known_settings
  before_validation :normalize_options

  scope :recent, -> { order(updated_at: :desc) }
  scope :by_hand, -> { where(agent: nil) }
  scope :directed, -> { where.not(agent: nil) }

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

  # Film Agent's Start: a film with the settings picked and no shots yet; DirectFilmJob plans them
  # from the brief. Nothing is charged here: the plan is free to the user, the takes are charged as
  # they're made.
  def self.direct!(user, brief:, seconds:, model_key:, options:, test_first:, characters: [])
    seconds = AGENT_LENGTHS.include?(seconds.to_i) ? seconds.to_i : AGENT_DEFAULT_LENGTH
    film = user.films.create!(title: brief.to_s.squish.truncate(MAX_TITLE, separator: " ").presence || UNTITLED, brief: brief.to_s.strip,
                              model_key: model_key, options: DEFAULT_OPTIONS.merge(options.to_h.slice(*DEFAULT_OPTIONS.keys)),
                              agent: { "seconds" => seconds, "test_first" => test_first == true,
                                       "character_ids" => characters.first(AGENT_MAX_CHARACTERS).map(&:id), "step" => "planning" })
    DirectFilmJob.perform_later(film)
    film
  end

  # About how many credits Film Agent spends on a film of `seconds` with these settings, as
  # { clips:, tests:, pictures:, voice:, total: }. An estimate: each shot is rounded up to a length the
  # engine offers, and the number of start pictures depends on the plan (one every 30 s assumed).
  def self.agent_estimate(model:, resolution:, sound:, seconds:, test_first:)
    quality = model.qualities.include?(resolution) ? resolution : (model.qualities.find { |q| q.to_i >= resolution.to_i } || model.qualities.last)
    clips = CreationModels.credits_for(model, "", { "duration" => seconds, "resolution" => quality, "sound" => sound && model.audio == true })
    draft = CreationModels.find("video", FilmShot::DRAFT_MODEL_KEY)
    tests = test_first && draft ? CreationModels.credits_for(draft, "", { "duration" => seconds, "resolution" => FilmShot::DRAFT_QUALITY, "sound" => false }) : 0
    pictures = (seconds / 30.0).ceil * CreditPricing.ai_image
    speech = CreationModels.for("speech").first
    characters = (seconds * Ai::FilmPlanner::WORDS_PER_SECOND * 6).round # about 6 characters a word, spaces included
    voice = speech ? CreationModels.credits_for(speech, "x" * characters) : 0
    { clips: clips, tests: tests, pictures: pictures, voice: voice, total: clips + tests + pictures + voice }
  end

  def directed? = agent.present?
  def agent_step = agent.to_h["step"]
  def planning? = agent_step == "planning"

  # Hand-directed films keep the old cap; a planned film may have more, shorter shots.
  def max_shots = directed? ? AGENT_MAX_SHOTS : MAX_SHOTS

  # The characters the user picked for the agent to cast (ones since deleted are left out).
  def agent_characters
    user.characters.where(id: Array(agent.to_h["character_ids"])).to_a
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
