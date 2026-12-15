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

  test "finds the pauses in a narration, including a silence that runs to its end" do
    ffmpeg = Media::Ffmpeg.new
    Dir.mktmpdir do |dir|
      path = File.join(dir, "voice.wav")
      # 1 s of tone, 0.5 s of silence, 1 s of tone, 0.4 s of silence.
      ffmpeg.send(:ffmpeg!, "-f", "lavfi", "-i", "sine=frequency=440:duration=1", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono",
                  "-f", "lavfi", "-i", "sine=frequency=440:duration=1", "-filter_complex",
                  "[1]atrim=0:0.5[gap];[1]atrim=0:0.4[end];[0][gap][2][end]concat=n=4:v=0:a=1", path)

      pauses = ffmpeg.silences(path)

      assert_equal 2, pauses.size
      assert_in_delta 1_000, pauses.first.first, 30
      assert_in_delta 1_500, pauses.first.last, 30
      assert_in_delta 2_500, pauses.last.first, 30
      assert_in_delta 2_900, pauses.last.last, 30
    end
  end

  test "film takes of different sizes, with and without sound, join into one clip with sound throughout" do
    ffmpeg = Media::Ffmpeg.new(width: 320, height: 180)
    Dir.mktmpdir do |dir|
      with_sound = File.join(dir, "a.mp4")
      silent = File.join(dir, "b.mp4")
      ffmpeg.send(:ffmpeg!, "-f", "lavfi", "-i", "testsrc=size=320x176:rate=24:duration=1", "-f", "lavfi", "-i", "sine=duration=1",
                  "-shortest", "-pix_fmt", "yuv420p", with_sound)
      ffmpeg.send(:ffmpeg!, "-f", "lavfi", "-i", "testsrc=size=240x240:rate=30:duration=1", "-pix_fmt", "yuv420p", silent)
      assert ffmpeg.audio?(with_sound)
      assert_not ffmpeg.audio?(silent)

      parts = [ with_sound, silent ].each_with_index.map do |path, index|
        ffmpeg.film_clip(path, File.join(dir, "part-#{index}.mp4"), width: 320, height: 180)
      end
      film = ffmpeg.concat(parts, File.join(dir, "film.mp4"))

      assert_equal [ 320, 180 ], ffmpeg.dimensions(film)
      assert ffmpeg.audio?(film)
      assert_in_delta 2_000, ffmpeg.duration_ms(film), 150

      frame = ffmpeg.last_frame(silent, File.join(dir, "last.jpg"))
      assert_equal [ 240, 240 ], ffmpeg.dimensions(frame)
    end
  end

  test "a Video studio clip keeps its picture and is brought to -16 LUFS, or loses its sound when it has none" do
    ffmpeg = Media::Ffmpeg.new
    Dir.mktmpdir do |dir|
      loud = File.join(dir, "loud.mp4")
      ffmpeg.send(:ffmpeg!, "-f", "lavfi", "-i", "testsrc=size=320x176:rate=24:duration=3", "-f", "lavfi", "-i",
                  "sine=frequency=440:duration=3,volume=8dB", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", loud)

      kept = ffmpeg.finish_clip(loud, File.join(dir, "kept.mp4"), sound: true)
      assert_in_delta(-16, ffmpeg.loudness(kept), 1.5)
      assert_equal [ 320, 176 ], ffmpeg.dimensions(kept)

      dropped = ffmpeg.finish_clip(loud, File.join(dir, "dropped.mp4"), sound: false)
      assert_not ffmpeg.audio?(dropped)
      assert_in_delta ffmpeg.duration_ms(loud), ffmpeg.duration_ms(dropped), 100

      silent = File.join(dir, "silent.mp4")
      ffmpeg.send(:ffmpeg!, "-f", "lavfi", "-i", "testsrc=size=320x176:rate=24:duration=1", "-pix_fmt", "yuv420p", silent)
      assert_not ffmpeg.audio?(ffmpeg.finish_clip(silent, File.join(dir, "still-silent.mp4"), sound: true))
    end
  end

  test "an AI clip shorter than its scene is slowed to fill it, not frozen on its last frame" do
    ffmpeg = Media::Ffmpeg.new(width: 320, height: 180)
    Dir.mktmpdir do |dir|
      clip = File.join(dir, "clip.mp4")
      ffmpeg.send(:ffmpeg!, "-f", "lavfi", "-i", "testsrc=size=320x180:rate=24:duration=2", "-pix_fmt", "yuv420p", clip)

      out = ffmpeg.video_clip(clip, 0, 60, File.join(dir, "out.mp4"), fps: 24, stretch: true)
      assert_in_delta 2_500, ffmpeg.duration_ms(out), 100

      last = ffmpeg.frame_at(out, File.join(dir, "a.jpg"), seconds: 2.35)
      before = ffmpeg.frame_at(out, File.join(dir, "b.jpg"), seconds: 2.05)
      assert_not_equal File.binread(last), File.binread(before), "still moving at the end"
    end
  end

  test "a picture fills the frame when its shape is close to the frame's, landscape or vertical" do
    wide = Media::Ffmpeg.new
    tall = Media::Ffmpeg.new(width: 1080, height: 1920)

    assert wide.send(:fill_ratio?, 1600, 900)
    assert_not wide.send(:fill_ratio?, 900, 1600)
    assert tall.send(:fill_ratio?, 900, 1600)
    assert_not tall.send(:fill_ratio?, 1600, 900), "a wide archive photo is shown whole over a blurred copy in a Short"
    assert tall.vertical?
    assert_not wide.vertical?
  end

  test "music is brought to the reference loudness before its volume, within the gain limit" do
    ffmpeg = Media::Ffmpeg.new
    tone = file_fixture("tone.mp3").to_s

    measured = ffmpeg.loudness(tone)
    assert_in_delta(-22.3, measured, 1.0, "the fixture tone measures about -22 LUFS")
    assert_in_delta 10**((Media::Ffmpeg::MUSIC_REFERENCE_LUFS - measured) / 20.0), ffmpeg.send(:music_level, tone), 0.001

    ffmpeg.define_singleton_method(:loudness) { |_path| -50.0 }
    assert_in_delta 10**(Media::Ffmpeg::MAX_MUSIC_GAIN_DB / 20.0), ffmpeg.send(:music_level, tone), 0.001, "a very quiet track is lifted at most 18 dB"
    ffmpeg.define_singleton_method(:loudness) { |_path| nil }
    assert_equal 1.0, ffmpeg.send(:music_level, tone), "a track that can't be measured is left as it is"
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
