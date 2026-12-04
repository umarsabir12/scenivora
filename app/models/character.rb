# A person the user keeps for Image studio: a name and one picture, made on the Characters page (drawn
# from a description, uploaded, or saved from one of their images). An image made with a character
# sends the picture along, so the engine draws the same face and clothes in the new scene (only
# engines with `references: true` in config/creation_models.yml). Video and storyboards don't use
# characters yet.
class Character < ApplicationRecord
  MAX_NAME = 40
  MAX_DESCRIPTION = 600
  PICTURE_TYPES = %w[image/jpeg image/png image/webp].freeze
  MAX_PICTURE_BYTES = 10.megabytes
  # Characters a user can keep; each is sent with every image that uses it.
  LIMIT = 24
  # A drawn character is a portrait made to be a good reference picture: one person, facing the
  # camera, on a plain background, so nothing else gets copied into later scenes.
  PORTRAIT = "%<description>s. A character reference portrait: this one person alone, seen from the waist up, " \
             "facing the camera, calm expression, even soft light, plain light grey background, nothing else " \
             "in the frame.".freeze
  PORTRAIT_SIZE = "1024x1536".freeze

  belongs_to :user
  # The Image studio creation drawing this character's picture (Characters page).
  belongs_to :portrait, class_name: "Creation", optional: true
  has_many :creations, dependent: :nullify
  has_one_attached :picture

  validates :name, presence: true, length: { maximum: MAX_NAME }
  validate :picture_fits, unless: :drawing?
  validate :within_limit, on: :create

  scope :recent, -> { order(created_at: :desc) }
  # Characters with a picture, the ones Image studio can use.
  scope :usable, -> { joins(:picture_attachment) }

  # Draws a new character from a description on the first engine that takes characters, charging its
  # credits as Image studio does. Returns the character, unsaved with errors when something is wrong.
  # Raises User::InsufficientCredits when the balance is too low.
  def self.draw!(user, name:, description:, style:)
    # Not through user.characters: charging the credits saves the user, which would save the character
    # (and an unpaid portrait) along with it.
    character = new(user: user, name: name)
    description = description.to_s.squish
    return character.tap { _1.errors.add(:base, "Describe the person") } if description.blank?
    return character.tap { _1.errors.add(:base, "Describe the person in up to #{MAX_DESCRIPTION} characters") } if description.length > MAX_DESCRIPTION
    return character.tap { _1.errors.add(:base, "Character drawing isn't available right now") } unless (model = CreationModels.with_references.first)

    character.portrait = Creation.new(user: user, kind: "image", model_key: model.key,
                                      prompt: format(PORTRAIT, description: description.delete_suffix(".")),
                                      options: { "style" => style, "size" => PORTRAIT_SIZE, "purpose" => "character",
                                                 "description" => description })
    return character unless character.valid? && character.portrait.valid?

    transaction do
      character.portrait = Creation.start!(user, character.portrait.attributes.slice("kind", "model_key", "prompt", "options"))
      character.save!
    end
    character
  end

  # A copy of an image result's picture, so removing either never takes the other's file.
  def self.from_creation(user, creation, name:)
    user.characters.build(name: name).tap { |character| character.copy_picture(creation) }
  end

  def copy_picture(creation)
    return unless creation&.ready? && creation.file.attached?

    picture.attach(io: StringIO.new(creation.file.download), filename: "character.#{creation.file.filename.extension}",
                   content_type: creation.file.content_type)
  end

  def description = portrait&.options&.dig("description")

  # Waiting for its portrait (Characters page shows it as being drawn).
  def drawing? = !picture.attached? && portrait.present? && !portrait.failed?
  def failed? = !picture.attached? && portrait&.failed?

  # The picture as a data URI, the way Runware takes a reference picture.
  def data_uri
    "data:#{picture.content_type};base64,#{Base64.strict_encode64(picture.download)}"
  end

  private
    def picture_fits
      return if failed?
      return errors.add(:base, "Add a picture of the character") unless picture.attached?

      errors.add(:base, "The picture must be a JPEG, PNG or WebP") unless PICTURE_TYPES.include?(picture.content_type)
      errors.add(:base, "The picture must be under 10 MB") if picture.byte_size > MAX_PICTURE_BYTES
    end

    def within_limit
      errors.add(:base, "You can keep up to #{LIMIT} characters. Remove one first.") if user && user.characters.count >= LIMIT
    end
end
