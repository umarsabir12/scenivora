# A person the user keeps for Image studio: a name, a front picture and up to ANGLES_KEPT more pictures
# of the same person from other angles. Made on the New character page, by picking one of four draft
# faces drawn from a description (Character.make_drafts!), whose "More like this one" angles are kept
# with it; by uploading a photo; or from one of the user's images ("Save as character" in Image
# studio's viewer). An image made with a character sends all its pictures along, so the engine draws
# the same face and clothes in the new scene (only engines with `references: true` in
# config/creation_models.yml). Video and storyboards don't use characters yet.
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
  # "More like this one" draws the picked face from these angles, each a reference picture worth
  # keeping. With the picked face sent along Klein costs more than twice as much ($0.0059 a draft,
  # measured 2026-12-04), so these are 2 credits each.
  ANGLES = { "3/4 left" => "turned three-quarters to the left", "3/4 right" => "turned three-quarters to the right",
             "Side" => "in side profile, facing left", "Front, smiling" => "facing the camera with a slight smile" }.freeze
  ANGLE_CREDITS = 2
  ANGLES_KEPT = 4
  # A draft is a portrait made to be a good reference picture: one person, facing the camera, on a
  # plain background, so nothing else gets copied into later scenes.
  PORTRAIT = "%<description>s. A character reference portrait: this one person alone, seen from the waist up, " \
             "%<angle>s, even soft light, plain light grey background, nothing else in the frame.".freeze
  FRONT = "facing the camera, calm expression".freeze
  PORTRAIT_SIZE = "1024x1536".freeze
  # Creations drawn as draft faces carry this purpose; Image studio and My media leave them out.
  DRAFT = "character_draft".freeze

  belongs_to :user
  # The draft face this character was picked from (New character page): its description and look.
  belongs_to :portrait, class_name: "Creation", optional: true
  has_many :creations, dependent: :nullify
  has_one_attached :picture
  # The same person from other angles, each named in its blob's metadata ("angle").
  has_many_attached :angles

  validates :name, presence: true, length: { maximum: MAX_NAME }
  validate :picture_fits
  validate :within_limit, on: :create

  scope :recent, -> { order(created_at: :desc) }

  # Starts DRAFTS draft faces from a description, all or none: each is an Image studio creation on
  # DRAFT_MODEL, charged and refunded like one. like: a ready draft whose face the new ones keep, one
  # per ANGLES ("More like this one", ANGLE_CREDITS each). session: groups one character's drafts on
  # the New character page. Returns [drafts, error message]; raises User::InsufficientCredits when the
  # balance is too low.
  def self.make_drafts!(user, name:, description:, style:, session:, like: nil)
    description = description.to_s.squish
    return [ [], "Describe the person" ] if description.blank? && like.nil?
    return [ [], "Describe the person in up to #{MAX_DESCRIPTION} characters" ] if description.length > MAX_DESCRIPTION

    options = { "style" => style, "size" => PORTRAIT_SIZE, "purpose" => DRAFT, "session" => session,
                "batch" => SecureRandom.uuid, "name" => name.to_s.squish.first(MAX_NAME), "description" => description }
    options["like"] = family_root(like) if like
    subject = description.presence&.delete_suffix(".") || "The same person"
    drafts = (like ? ANGLES.first(DRAFTS) : [ [ nil, FRONT ] ] * DRAFTS).map do |label, angle|
      { kind: "image", model_key: DRAFT_MODEL, options: options.merge("angle" => label).compact,
        prompt: format(PORTRAIT, description: subject, angle: angle) }
    end
    check = Creation.new(user: user, **drafts.first)
    return [ [], check.errors.full_messages.to_sentence ] unless check.valid?

    credits = ANGLE_CREDITS if like
    [ transaction { drafts.map { |attributes| Creation.start!(user, attributes, credits) } }, nil ]
  end

  # The first draft of a face, which its "More like this one" angles point back to.
  def self.family_root(draft) = draft.options["like"] || draft.id

  # The other ready drafts of the same face as draft (its first draft and its angles), oldest first.
  def self.same_person(user, draft)
    root = family_root(draft)
    user.creations.character_drafts.ready.where.not(id: draft.id)
        .where("creations.id = :root OR creations.options->>'like' = :like", root: root, like: root.to_s)
        .order(:id).with_attached_file.select { |entry| entry.file.attached? }
  end

  # A copy of an image result's picture, so removing either never takes the other's file. A draft
  # stays linked as the portrait, for its description and look, and brings the other drafts of the
  # same face as angles (the angled ones first).
  def self.from_creation(user, creation, name:)
    user.characters.build(name: name).tap do |character|
      character.copy_picture(creation)
      next unless creation&.options&.dig("purpose") == DRAFT

      character.portrait = creation
      same_person(user, creation).sort_by { |draft| draft.options["angle"] ? 0 : 1 }.first(ANGLES_KEPT).each do |draft|
        character.angles.attach(io: StringIO.new(draft.file.download), filename: "angle.#{draft.file.filename.extension}",
                                content_type: draft.file.content_type, metadata: { "angle" => draft.options["angle"] || "Front" })
      end
    end
  end

  def copy_picture(creation)
    return unless creation&.ready? && creation.file.attached?

    picture.attach(io: StringIO.new(creation.file.download), filename: "character.#{creation.file.filename.extension}",
                   content_type: creation.file.content_type)
  end

  # The angle pictures by name, e.g. { "Side" => attachment }; the first of each name.
  def angle_views
    angles.each_with_object({}) { |angle, views| views[angle.blob.metadata["angle"] || "Angle"] ||= angle }
  end

  # How they look and the look they were drawn in: their own (a starter's), else their draft's; nil when
  # uploaded or saved from an image.
  def description = super || portrait&.options&.dig("description")
  def style = super || portrait&.style

  # A copy of a Starter cast character, front and angles, for the user to use like their own.
  def self.from_starter(user, starter)
    user.characters.build(name: starter.name, description: starter.description, style: starter.style, starter_key: starter.key).tap do |character|
      character.picture.attach(io: File.open(starter.front_file), filename: "character.jpg", content_type: "image/jpeg")
      starter.angle_files.each do |angle, path|
        character.angles.attach(io: File.open(path), filename: "angle.jpg", content_type: "image/jpeg", metadata: { "angle" => angle })
      end
    end
  end

  # The picture as a data URI, the way Runware takes a reference picture.
  def data_uri = self.class.data_uri(picture)

  # Every picture of the character (front first, then the angles), the way Runware takes them.
  def reference_uris
    [ data_uri, *angles.map { |angle| self.class.data_uri(angle) } ]
  end

  def self.data_uri(attachment)
    "data:#{attachment.content_type};base64,#{Base64.strict_encode64(attachment.download)}"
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
