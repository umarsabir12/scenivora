# A person the user keeps for Image studio: a name and one picture, from one of their images or
# uploaded. An image made with a character sends the picture along, so the engine draws the same
# face and clothes in the new scene (only engines with `references: true` in
# config/creation_models.yml). Video and storyboards don't use characters yet.
class Character < ApplicationRecord
  MAX_NAME = 40
  PICTURE_TYPES = %w[image/jpeg image/png image/webp].freeze
  MAX_PICTURE_BYTES = 10.megabytes
  # Characters a user can keep; each is sent with every image that uses it.
  LIMIT = 24

  belongs_to :user
  has_many :creations, dependent: :nullify
  has_one_attached :picture

  validates :name, presence: true, length: { maximum: MAX_NAME }
  validate :picture_fits
  validate :within_limit, on: :create

  scope :recent, -> { order(created_at: :desc) }

  # A copy of an image result's picture, so removing either never takes the other's file.
  def self.from_creation(user, creation, name:)
    character = user.characters.build(name: name)
    if creation&.ready? && creation.file.attached?
      character.picture.attach(io: StringIO.new(creation.file.download), filename: "character.#{creation.file.filename.extension}",
                               content_type: creation.file.content_type)
    end
    character
  end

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
