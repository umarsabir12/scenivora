# A person the user keeps for Image studio: a name and one picture. Made on the New character page,
# by picking one of four draft faces drawn from a description (Character.make_drafts!), by uploading
# a photo, or from one of the user's images ("Save as character" in Image studio's viewer). An image
# made with a character sends the picture along, so the engine draws the same face and clothes in the
# new scene (only engines with `references: true` in config/creation_models.yml). Video and
# storyboards don't use characters yet.
class Character < ApplicationRecord
  MAX_NAME = 40
  MAX_DESCRIPTION = 600
  PICTURE_TYPES = %w[image/jpeg image/png image/webp].freeze
  MAX_PICTURE_BYTES = 10.megabytes
  # Characters a user can keep; each is sent with every image that uses it.
  LIMIT = 24
  # Draft faces per press of "Make 4 new faces" or "More like this one".
  DRAFTS = 4
  # The cheap engine the drafts are drawn on (1 credit each).
  DRAFT_MODEL = "runware-flux-3-klein".freeze
  # A draft is a portrait made to be a good reference picture: one person, facing the camera, on a
  # plain background, so nothing else gets copied into later scenes.
  PORTRAIT = "%<description>s. A character reference portrait: this one person alone, seen from the waist up, " \
             "facing the camera, calm expression, even soft light, plain light grey background, nothing else " \
             "in the frame.".freeze
  PORTRAIT_SIZE = "1024x1536".freeze
  # Creations drawn as draft faces carry this purpose; Image studio and My media leave them out.
  DRAFT = "character_draft".freeze

  belongs_to :user
  # The draft face this character was picked from (New character page): its description and look.
  belongs_to :portrait, class_name: "Creation", optional: true
  has_many :creations, dependent: :nullify
  has_one_attached :picture

  validates :name, presence: true, length: { maximum: MAX_NAME }
  validate :picture_fits
  validate :within_limit, on: :create

  scope :recent, -> { order(created_at: :desc) }

  # Starts DRAFTS draft faces from a description, all or none: each is an Image studio creation on
  # DRAFT_MODEL, charged and refunded like one. like: a ready draft whose face the new ones keep
  # ("More like this one"). session: groups one character's drafts on the New character page.
  # Returns [drafts, error message]; raises User::InsufficientCredits when the balance is too low.
  def self.make_drafts!(user, name:, description:, style:, session:, like: nil)
    description = description.to_s.squish
    return [ [], "Describe the person" ] if description.blank? && like.nil?
    return [ [], "Describe the person in up to #{MAX_DESCRIPTION} characters" ] if description.length > MAX_DESCRIPTION

    options = { "style" => style, "size" => PORTRAIT_SIZE, "purpose" => DRAFT, "session" => session,
                "batch" => SecureRandom.uuid, "name" => name.to_s.squish.first(MAX_NAME), "description" => description }
    options["like"] = like.id if like
    attributes = { kind: "image", model_key: DRAFT_MODEL, options: options,
                   prompt: format(PORTRAIT, description: description.presence&.delete_suffix(".") || "The same person") }
    check = Creation.new(user: user, **attributes)
    return [ [], check.errors.full_messages.to_sentence ] unless check.valid?

    [ transaction { Array.new(DRAFTS) { Creation.start!(user, attributes) } }, nil ]
  end

  # A copy of an image result's picture, so removing either never takes the other's file. A draft
  # stays linked as the portrait, for its description and look.
  def self.from_creation(user, creation, name:)
    user.characters.build(name: name).tap do |character|
      character.copy_picture(creation)
      character.portrait = creation if creation&.options&.dig("purpose") == DRAFT
    end
  end

  def copy_picture(creation)
    return unless creation&.ready? && creation.file.attached?

    picture.attach(io: StringIO.new(creation.file.download), filename: "character.#{creation.file.filename.extension}",
                   content_type: creation.file.content_type)
  end

  def description = portrait&.options&.dig("description")
  # The look it was drawn in, or nil when uploaded or saved from an image.
  def style = portrait&.style

  # The picture as a data URI, the way Runware takes a reference picture.
  def data_uri
    "data:#{picture.content_type};base64,#{Base64.strict_encode64(picture.download)}"
  end

  private
    def picture_fits
      return errors.add(:base, "Add a picture of the character") unless picture.attached?

      errors.add(:base, "The picture must be a JPEG, PNG or WebP") unless PICTURE_TYPES.include?(picture.content_type)
      errors.add(:base, "The picture must be under 10 MB") if picture.byte_size > MAX_PICTURE_BYTES
    end

    def within_limit
      errors.add(:base, "You can keep up to #{LIMIT} characters. Remove one first.") if user && user.characters.count >= LIMIT
    end
end
