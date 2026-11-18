# The models each single tool offers, read from config/creation_models.yml.
module CreationModels
  KINDS = %w[video image speech text].freeze

  Model = Data.define(:key, :name, :provider, :model, :price, :credits_per_1000_characters, :credits_per_image,
                      :credits_per_second, :durations, :sizes, :audio, :settings, :picture_sets_size, :product, :tagline) do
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

  # Every length any video model offers, for the length choices on Create video.
  def self.video_durations
    self.for("video").flat_map(&:durations).compact.uniq.sort
  end

  def self.find(kind, key)
    self.for(kind).find { |model| model.key == key }
  end

  # Credits for one creation: speech per started 1,000 characters, images per image, video per second
  # at the chosen quality.
  def self.credits_for(model, prompt, options = {})
    if model.credits_per_second
      options["duration"].to_i * model.credits_per_second.fetch(options["resolution"].to_s, 0).to_i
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
