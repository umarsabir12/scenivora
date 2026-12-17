require "test_helper"

class Board::AnimatorTest < ActiveSupport::TestCase
  # Stands in for Media::Ffmpeg: keeps the frames it was given.
  class FakeFfmpeg
    attr_reader :frames

    def frames_clip(pattern, frames, output_path, fps:)
      @frames = Array.new(frames) { |n| Digest::SHA1.hexdigest(File.binread(format(pattern, n))) }
      File.binwrite(output_path, "clip")
      output_path
    end
  end

  setup do
    skip "rsvg-convert is not installed" unless system("rsvg-convert --version", out: File::NULL, err: File::NULL)
    plan = [ Board::Plan.scene("pieces" => [ { "type" => "dice", "faces" => [ 1, 6 ], "total" => true }, { "type" => "write", "text" => "Why?" } ]),
             Board::Plan.scene("page" => "new", "pieces" => [ { "type" => "fraction", "top" => 6, "bottom" => 36, "simplify" => true } ]) ]
    @layout = Board::Layout.new(plan, width: 360, height: 640)
  end

  test "a still of a scene's finished board" do
    Dir.mktmpdir do |dir|
      path = Board::Animator.new(@layout).still(0, File.join(dir, "still.png"))

      assert_equal "\x89PNG".b, File.binread(path, 4)
    end
  end

  test "a clip draws the pieces in on their times, the same state rendered once" do
    ffmpeg = FakeFfmpeg.new
    Dir.mktmpdir do |dir|
      Board::Animator.new(@layout, ffmpeg: ffmpeg).clip(0, [ 0.0, 1.5 ], 60, 30, File.join(dir, "clip.mp4"))

      assert_equal 60, ffmpeg.frames.size
      assert_equal ffmpeg.frames[0], ffmpeg.frames[1], "the board changes 15 times a second at most"
      assert_not_equal ffmpeg.frames[0], ffmpeg.frames[30]
      assert_equal ffmpeg.frames[58], ffmpeg.frames[59], "drawn by the end"
      assert_empty Dir.glob(File.join(dir, "clip.mp4-frames", "*")), "frames are cleaned up"
    end
  end

  test "a scene on a new page scrolls to it" do
    ffmpeg = FakeFfmpeg.new
    Dir.mktmpdir do |dir|
      Board::Animator.new(@layout, ffmpeg: ffmpeg).clip(1, [ 1.0 ], 45, 30, File.join(dir, "clip.mp4"))

      assert_not_equal ffmpeg.frames[0], ffmpeg.frames[24], "the camera moved"
    end
  end
end
