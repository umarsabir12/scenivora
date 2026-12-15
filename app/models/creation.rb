# One thing a user made with a single tool (Video studio, Image studio or Text to speech), outside any
# YouTube project. Credits are charged when it's asked for and refunded if it fails.
class Creation < ApplicationRecord
  MAX_SPEECH_CHARACTERS = 10_000
  MAX_IMAGE_PROMPT = 1_000
  SPEED_RANGE = (0.75..1.25).freeze
  # Styles the image and video tools offer; the generators add their safety rules (no text or logos).
  # Real people may be shown (GenerateCreationJob::STUDIO_REAL_PEOPLE).
  IMAGE_STYLES = Ai::ImageGenerator::LOOKS
  IMAGE_SIZES = { "1536x1024" => "Landscape", "1024x1536" => "Portrait", "1024x1024" => "Square",
                  Ai::ImageGenerator::THUMBNAIL_SIZE => "YouTube thumbnail" }.freeze
  MAX_VIDEO_PROMPT = 1_000
  VIDEO_SHAPES = { "landscape" => "Landscape", "portrait" => "Portrait", "square" => "Square" }.freeze
  START_IMAGE_TYPES = %w[image/jpeg image/png image/webp].freeze
  MAX_START_IMAGE_BYTES = 10.megabytes

  belongs_to :user
  # A take of one shot in a Video studio film ("Direct multiple clips").
  belongs_to :film_shot, optional: true
  # Image studio: the person whose picture is sent along, so the image keeps their look.
  belongs_to :character, optional: true
  has_many :api_usages, dependent: :nullify
  has_one_attached :file
  # Video studio: the picture a clip starts from, uploaded or taken from an image result.
  has_one_attached :input_image

  enum :status, { pending: "pending", processing: "processing", ready: "ready", failed: "failed" }, validate: true

  validates :kind, inclusion: { in: CreationModels::KINDS }
  validates :prompt, presence: true
  validates :prompt, length: { maximum: MAX_SPEECH_CHARACTERS }, if: -> { kind == "speech" }
  validates :prompt, length: { maximum: MAX_IMAGE_PROMPT }, if: -> { kind == "image" }
  validates :prompt, length: { maximum: MAX_VIDEO_PROMPT }, if: -> { kind == "video" }
  validate :known_model
  validate :speech_options, if: -> { kind == "speech" }
  validate :image_options, if: -> { kind == "image" }
  validate :video_options, if: -> { kind == "video" }
  before_validation :normalize_video_options, if: -> { kind == "video" }

  scope :recent, -> { order(created_at: :desc) }
  # Draft faces drawn on the New character page, shown only there (not in Image studio or My media).
  scope :character_drafts, -> { where("creations.options @> ?", { purpose: Character::DRAFT }.to_json) }
  # Those and the single portraits characters were drawn as before drafts (purpose "character").
  scope :character_pictures, -> { where("creations.options->>'purpose' IN (?)", [ Character::DRAFT, "character" ]) }

  def model
    CreationModels.find(kind, model_key)
  end

  def voice = options["voice"]
  def speed = options["speed"].to_f
  def style = options["style"]
  def size = options["size"]
  def shape = options["shape"]
  def duration = options["duration"].to_i
  def resolution = options["resolution"]
  def sound? = options["sound"] != false
  # A film shot's draft take (FilmShot#take_settings).
  def draft? = options["draft"] == true

  # Charges the user and queues the work. Raises User::InsufficientCredits when the balance is too low.
  # credits: a price other than the model's (a character's angle drafts, Character.make_drafts!).
  def self.start!(user, attributes, credits = nil)
    creation = user.creations.build(attributes)
    creation.credits_charged = credits || (creation.model ? CreationModels.credits_for(creation.model, creation.prompt, creation.options) : 0)
    return creation unless creation.valid?

    transaction do
      user.charge_credits!(creation.credits_charged, reason: "create_#{creation.kind}") if creation.credits_charged.positive?
      creation.save!
    end
    GenerateCreationJob.perform_later(creation)
    creation
  end

  private
    def known_model
      errors.add(:model_key, "isn't offered for this tool") unless model
    end

    def speech_options
      errors.add(:base, "Choose a voice") unless Ai::SpeechGenerator::VOICES.key?(voice)
      errors.add(:base, "Speed must be between #{SPEED_RANGE.min} and #{SPEED_RANGE.max}") unless SPEED_RANGE.cover?(speed)
    end

    def image_options
      errors.add(:base, "Choose a style") unless IMAGE_STYLES.key?(style)
      errors.add(:base, "Choose a size") unless IMAGE_SIZES.key?(size)
      return unless character

      errors.add(:base, "That character isn't yours") unless character.user_id == user_id
      errors.add(:base, "#{model.name} can't use a character yet. Pick #{CreationModels.with_references.map(&:name).to_sentence(two_words_connector: " or ", last_word_connector: " or ")}.") if model && !model.references
    end

    # The form sends strings; store the length as a number and the sound switch as true or false.
    def normalize_video_options
      self.options = options.merge("duration" => options["duration"].to_i,
                                   "sound" => ActiveModel::Type::Boolean.new.cast(options.fetch("sound", true)) != false)
    end

    def video_options
      errors.add(:base, "Choose a style") unless IMAGE_STYLES.key?(style)
      errors.add(:base, "Choose a shape") unless VIDEO_SHAPES.key?(shape)
      return unless model

      errors.add(:base, "This engine doesn't make #{duration}-second clips") unless model.durations.include?(duration)
      errors.add(:base, "This engine doesn't offer #{resolution}") unless model.qualities.include?(resolution)
      if VIDEO_SHAPES.key?(shape) && model.qualities.include?(resolution) && !model.sizes.to_h.fetch(resolution).key?(shape)
        errors.add(:base, "#{model.name} doesn't make #{VIDEO_SHAPES[shape].downcase} clips. Pick another shape or engine")
      end
      return unless input_image.attached?

      errors.add(:base, "The starting image must be a JPEG, PNG or WebP") unless START_IMAGE_TYPES.include?(input_image.content_type)
      errors.add(:base, "The starting image must be under 10 MB") if input_image.byte_size > MAX_START_IMAGE_BYTES
    end
end
