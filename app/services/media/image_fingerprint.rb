require "tmpdir"

module Media
  # A 256-bit fingerprint of what a picture looks like (a difference hash: its middle 80% evened out in
  # brightness and shrunk to 17×16 grey pixels, each bit saying whether a pixel is brighter than the one
  # to its right), so two files of the same picture count as one. Project 48 showed Edward VIII's
  # abdication document twice in a row, as "Edward_abdication.png" ("Statement of Abdication") and
  # "Instrument_of_Abdication.jpg", whose names and captions share nothing. Free: local ffmpeg on the small preview.
  class ImageFingerprint
    WIDTH = 17
    HEIGHT = 16
    # Fingerprints this many bits apart or fewer are the same picture (a rescan, a crop, a recolour).
    # Measured on project 48: the two scans of the abdication document 20 bits apart, every pair of
    # different pictures 34 or more (six pictures; a plain 9×8 hash couldn't tell them apart).
    SAME_PICTURE_BITS = 24

    def initialize(previews: PreviewFetcher.new, ffmpeg: Ffmpeg.new)
      @previews = previews
      @ffmpeg = ffmpeg
    end

    # The fingerprint as an Integer, or nil when the picture can't be previewed.
    def call(media)
      jpeg = @previews.jpeg(media) or return
      Dir.mktmpdir("fingerprint") do |dir|
        source = File.join(dir, "preview.jpg")
        File.binwrite(source, jpeg)
        self.class.hash_of(@ffmpeg.grey_pixels(source, File.join(dir, "pixels.raw"), width: WIDTH, height: HEIGHT))
      end
    rescue Media::Error, Ffmpeg::Error => e
      Rails.logger.warn("No fingerprint for #{media.image_url}: #{e.message}")
      nil
    end

    # WIDTH × HEIGHT grey bytes, a row at a time, as the difference hash.
    def self.hash_of(pixels)
      bytes = pixels.bytes
      (0...HEIGHT).flat_map { |row| (0...WIDTH - 1).map { |col| bytes[row * WIDTH + col] > bytes[row * WIDTH + col + 1] ? 1 : 0 } }
                  .reduce(0) { |hash, bit| (hash << 1) | bit }
    end

    def self.same?(first, second)
      first && second && (first ^ second).to_s(2).count("1") <= SAME_PICTURE_BITS
    end
  end
end
