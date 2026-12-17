module Board
  # The board's handwriting font (Kalam, vendor/fonts) for rsvg-convert, without installing it: a
  # fontconfig file that adds vendor/fonts to the system's fonts. On macOS, Pango asks Core Text for
  # fonts unless PANGOCAIRO_BACKEND is "fc", so that is set too (Linux uses fontconfig anyway).
  module Fonts
    DIR = Rails.root.join("vendor/fonts")
    SYSTEM_CONFIGS = %w[/etc/fonts/fonts.conf /opt/homebrew/etc/fonts/fonts.conf /usr/local/etc/fonts/fonts.conf].freeze

    def self.env
      @env ||= { "FONTCONFIG_FILE" => config_path.to_s, "PANGOCAIRO_BACKEND" => "fc" }
    end

    def self.config_path
      path = Rails.root.join("tmp/board/fonts.conf")
      FileUtils.mkdir_p(path.dirname)
      includes = SYSTEM_CONFIGS.map { |file| %(<include ignore_missing="yes">#{file}</include>) }.join
      File.write(path, <<~XML)
        <?xml version="1.0"?>
        <!DOCTYPE fontconfig SYSTEM "fonts.dtd">
        <fontconfig>#{includes}<dir>#{DIR}</dir><cachedir>#{path.dirname.join("cache")}</cachedir></fontconfig>
      XML
      path
    end
  end
end
