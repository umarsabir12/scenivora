# The models each single tool offers, read from config/creation_models.yml.
module CreationModels
  KINDS = %w[video image speech].freeze

  Model = Data.define(:key, :name, :provider, :model, :price, :credits_per_1000_characters, :credits_per_image,
                      :credits_per_second, :credits_per_second_with_sound, :durations, :sizes, :audio, :sound_setting,
                      :settings, :picture_sets_size, :picture_drops_size, :product, :tagline, :tags, :speed, :references) do
    # Video models: the qualities offered, e.g. ["720p", "1080p"].
    def qualities = sizes.to_h.keys

    # For the model picker, e.g. "1 credit per 1,000 characters".
    def credit_label
      if credits_per_second
        "from #{credits_per_second.values.min} credits per second"
      elsif credits_per_1000_characters
        "#{credits_per_1000_characters} #{"credit".pluralize(credits_per_1000_characters)} per 1,000 characters"
      elsif credits_per_image
        "#{credits_per_image} #{"credit".pluralize(credits_per_image)} per image"
      end
    end
  end

  def self.for(kind)
    Array(config[kind]).map do |entry|
      Model.new(**Model.members.index_with { |member| entry[member.to_s] })
    end
  end

  # Every length any video model offers, for the length choices on Video studio.
  def self.video_durations
    self.for("video").flat_map(&:durations).compact.uniq.sort
  end

  # Image models that can take a character's picture along with the prompt.
  def self.with_references
    self.for("image").select(&:references)
  end

  def self.find(kind, key)
    self.for(kind).find { |model| model.key == key }
  end

  # A video engine by key: an opening-clip engine (the "opening" list, not offered on Video studio)
  # or a Video studio one.
  def self.find_video(key)
    find("opening", key) || find("video", key)
  end

  # Credits for one creation: speech per started 1,000 characters, images per image, video per second
  # at the chosen quality (at the with-sound rate when the engine charges more for sound and it's on).
  def self.credits_for(model, prompt, options = {})
    if model.credits_per_second
      sound = model.credits_per_second_with_sound && ActiveModel::Type::Boolean.new.cast(options["sound"]) != false
      rates = sound ? model.credits_per_second_with_sound : model.credits_per_second
      options["duration"].to_i * rates.fetch(options["resolution"].to_s, 0).to_i
    elsif model.credits_per_1000_characters
      (prompt.to_s.length / 1000.0).ceil * model.credits_per_1000_characters
    else
      model.credits_per_image.to_i
    end
  end

  def self.config
    @config ||= YAML.load_file(Rails.root.join("config/creation_models.yml"))
  end
end
