require "test_helper"

class Media::ImageFingerprintTest < ActiveSupport::TestCase
  # Hands the fingerprint a local picture as the "preview".
  class FilePreviews
    def initialize(paths)
      @paths = paths
    end

    def jpeg(media)
      File.binread(@paths.fetch(media.image_url))
    end
  end

  Picture = Struct.new(:image_url)

  test "a rescan with another border and tint is the same picture; a different picture is not" do
    Dir.mktmpdir do |dir|
      ffmpeg = Media::Ffmpeg.new
      original = File.join(dir, "original.jpg")
      rescan = File.join(dir, "rescan.jpg")
      other = File.join(dir, "other.jpg")
      ffmpeg.send(:ffmpeg!, "-f", "lavfi", "-i", "testsrc=size=640x480", "-frames:v", "1", original)
      ffmpeg.send(:ffmpeg!, "-i", original, "-frames:v", "1", "-vf", "pad=iw+40:ih+40:20:20:color=white,eq=brightness=0.08:saturation=0.5", rescan)
      ffmpeg.send(:ffmpeg!, "-f", "lavfi", "-i", "mandelbrot=size=640x480", "-frames:v", "1", other)

      fingerprint = Media::ImageFingerprint.new(previews: FilePreviews.new("a" => original, "b" => rescan, "c" => other))
      a, b, c = %w[a b c].map { |url| fingerprint.call(Picture.new(url)) }

      assert Media::ImageFingerprint.same?(a, b)
      assert_not Media::ImageFingerprint.same?(a, c)
      assert_nil Media::ImageFingerprint.same?(a, nil), "no fingerprint is never a match"
    end
  end
end
