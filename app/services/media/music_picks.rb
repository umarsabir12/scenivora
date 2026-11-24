module Media
  # Hand-picked background music for each tone (config/music.yml), as search results, so the Render
  # page can list them first and "Finish my video" can use one without trusting Commons search.
  class MusicPicks
    def self.for(tone)
      Array(config[tone.to_s]).map do |row|
        AudioResult.new(provider: "wikimedia_commons", content_type: nil, **row.symbolize_keys)
      end
    end

    def self.config
      @config ||= YAML.load_file(Rails.root.join("config/music.yml"))
    end
  end
end
