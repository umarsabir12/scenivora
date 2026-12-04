# The Starter cast on My characters (config/starter_characters.yml): ready-made characters with a
# front picture and four angles in app/assets/images/starter_characters/<key>/, that a user adds to
# their own characters for free (Character.from_starter).
class StarterCharacter
  DIR = Rails.root.join("app/assets/images/starter_characters")
  # The angle pictures each starter has, by file name, as "More like this one" draws them.
  ANGLE_FILES = { "3/4 left" => "three-quarter-left", "3/4 right" => "three-quarter-right", "Side" => "side",
                  "Front, smiling" => "smiling" }.freeze

  attr_reader :key, :name, :description, :style

  def self.all
    @all ||= YAML.load_file(Rails.root.join("config/starter_characters.yml")).map { |entry| new(**entry.symbolize_keys) }
  end

  # Only the starters whose pictures have been made.
  def self.ready = all.select(&:ready?)

  def self.find(key) = ready.find { |starter| starter.key == key }

  def initialize(key:, name:, description:, style:)
    @key, @name, @description, @style = key, name, description, style
  end

  def ready? = front_file.exist?

  def front_file = DIR.join(key, "front.jpg")
  def asset(file) = "starter_characters/#{key}/#{file}.jpg"

  # { "3/4 left" => Pathname, ... } for the angle pictures that exist.
  def angle_files
    ANGLE_FILES.transform_values { |file| DIR.join(key, "#{file}.jpg") }.select { |_angle, path| path.exist? }
  end
end
