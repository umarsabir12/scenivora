require "test_helper"

class Media::FfmpegTest < ActiveSupport::TestCase
  test "raises a clear install hint when ffmpeg is not on the PATH" do
    original_path = ENV["PATH"]
    original_bins = ENV.values_at("FFMPEG_BIN", "FFPROBE_BIN")
    ENV["PATH"] = ""
    ENV["FFMPEG_BIN"] = ENV["FFPROBE_BIN"] = "/nonexistent/ffmpeg"

    error = assert_raises(Media::Ffmpeg::Error) do
      Media::Ffmpeg.new.duration_ms("/tmp/does-not-matter.mp3")
    end

    assert_match "brew install ffmpeg", error.message
  ensure
    ENV["PATH"] = original_path
    ENV["FFMPEG_BIN"], ENV["FFPROBE_BIN"] = original_bins
  end

  test "footage cuts never reach the clip's last moments, where old films go black" do
    ffmpeg = Media::Ffmpeg.new
    ffmpeg.define_singleton_method(:duration_ms) { |_source| 17_464 }

    # Project 25's scene 10: a 7.1 s scene from 4.4 s into the 17.5 s Dover film, in two shots.
    jump_ms = ffmpeg.send(:footage_jump_ms, "dover.webm", 4_366, 213, 30, 2)

    assert_operator jump_ms, :>=, Media::Ffmpeg::MIN_JUMP_MS
    assert_operator 4_366 + 7_100 + jump_ms, :<=, 17_464 - Media::Ffmpeg::FOOTAGE_END_MARGIN_MS
  end

  test "a long scene is cut into shots of 3 to 5 seconds that add up to its frames" do
    assert_equal [ 138, 138 ], Media::Ffmpeg.shot_frames(276, 30), "9.2 s: two shots"
    assert_equal [ 108, 108, 108 ], Media::Ffmpeg.shot_frames(324, 30), "10.8 s: three, not two of 5.4 s"
    assert_equal [ 150 ], Media::Ffmpeg.shot_frames(150, 30), "5 s: one shot"
    assert_equal [ 177 ], Media::Ffmpeg.shot_frames(177, 30), "5.9 s: two shots would be under 3 s"
    assert_equal [ 60 ], Media::Ffmpeg.shot_frames(60, 30)

    [ 181, 299, 451, 1000 ].each do |frames|
      shots = Media::Ffmpeg.shot_frames(frames, 30)
      assert_equal frames, shots.sum
      assert shots.all? { |shot| shot.between?(90, 150) }, "#{frames} frames: #{shots.inspect}"
    end
  end
end
