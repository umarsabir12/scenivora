require "test_helper"

class FinishVideoJobTest < ActiveJob::TestCase
  class FakeMusicSearch
    def initialize(results) = @results = results
    def search(_query, limit: 8) = @results
  end

  CALM = Media::AudioResult.new(provider: "wikimedia_commons", title: "Calm piano", audio_url: "https://upload.wikimedia.org/calm.ogg",
                                page_url: "https://commons.wikimedia.org/wiki/File:Calm.ogg", credit: "Kim", license: "CC BY 4.0",
                                duration_ms: 90_000, content_type: "audio/ogg")

  setup do
    @project = project_with_approved_scenes(status: "scenes_ready")
    @project.update!(settings: @project.settings.merge("storyboard" => true, "finish" => { "step" => "voice" }))
    @project.update!(video_type: "mystery")
    @project.voice_track.destroy!
    @voiced = []
  end

  # Runs the job with the voice, music and render jobs replaced by fakes that succeed.
  def finish(picks: nil, music: [ CALM ], render: ->(project) { attach_rendered_video(project) })
    voiced = @voiced
    voice = lambda do |track|
      voiced << track.voice_name
      track.file.attach(io: StringIO.new("mp3"), filename: "n.mp3", content_type: "audio/mpeg")
      track.update!(status: "ready", duration_ms: 20_000, script_digest: track.project.latest_script.digest)
    end
    prepare = lambda do |track|
      track.file.attach(io: StringIO.new("ogg"), filename: "calm.ogg", content_type: "audio/ogg")
      track.update!(status: "ready", duration_ms: 90_000)
    end
    detailed = @detailed = []
    details = ->(project) { detailed << project.id; project.update!(yt_title: "Why We Procrastinate") }
    with_stubbed_method(GenerateMetadataJob, :perform_now, details) do
    with_stubbed_method(GenerateVoiceJob, :perform_now, voice) do
      with_stubbed_method(PrepareMusicTrackJob, :perform_now, prepare) do
        # Called through a wrapper: the stub runs with RenderVideoJob as self, and the fake needs this test's helpers.
        with_stubbed_method(RenderVideoJob, :perform_now, ->(project) { render.call(project) }) do
          with_stubbed_new(Media::CommonsAudioSearch, FakeMusicSearch.new(music)) do
            if picks
              with_stubbed_method(Media::MusicPicks, :for, ->(_tone) { picks }) { FinishVideoJob.perform_now(@project) }
            else
              FinishVideoJob.perform_now(@project)
            end
          end
        end
      end
    end
    end
    @project.reload
  end

  test "makes the voice in the type's narrator, confirms it, adds the hand-picked music and renders" do
    finish

    assert_equal [ "george" ], @voiced
    assert @project.voice_track.confirmed?
    assert_equal BigDecimal("1.1"), @project.voice_track.speed, "a long video's narration starts at 1.1x"
    assert_equal Media::MusicPicks.for(@project.tone).first.title, @project.music_track.title
    assert @project.music_track.ready?
    assert @project.rendered?
    assert_equal [ @project.id ], @detailed, "the YouTube details are written"
    assert_equal "Why We Procrastinate", @project.yt_title
    assert_equal({ "step" => "done" }, @project.settings["finish"])
    assert_not @project.finishing?
  end

  test "keeps a ready voice made from this script, and a music track the user chose" do
    voice = @project.create_voice_track!(kind: "voice", voice_name: "heart", speed: 1.1, duration_ms: 20_000,
                                         script_digest: @project.latest_script.digest)
    voice.file.attach(io: StringIO.new("mp3"), filename: "n.mp3", content_type: "audio/mpeg")
    voice.update!(status: "ready")
    ready_music_track(@project)

    @project.update!(yt_title: "My own title")
    finish(music: [])

    assert_empty @detailed, "details the user already has are kept"
    assert_empty @voiced
    assert_equal "heart", @project.voice_track.voice_name
    assert_equal "Calm piano", @project.music_track.title
    assert @project.rendered?
  end

  test "a ready voice in another narrator is made again in the one now chosen" do
    track = @project.create_voice_track!(kind: "voice", voice_name: "george", speed: 1.0, duration_ms: 20_000,
                                         script_digest: @project.latest_script.digest)
    track.file.attach(io: StringIO.new("mp3"), filename: "n.mp3", content_type: "audio/mpeg")
    track.update!(status: "ready")
    @project.update!(voice_name: "bella")

    finish

    assert_equal [ "bella" ], @voiced
  end

  test "with no hand-picked track it uses the first search result" do
    finish(picks: [])

    assert_equal "Calm piano", @project.music_track.title
  end

  test "adds no music when the user removed it" do
    @project.merge_settings!({ "no_music" => true })

    finish

    assert_nil @project.reload.music_track
    assert_equal "done", @project.settings.dig("finish", "step")
  end

  test "with no music at all the video is narration only, and says so" do
    finish(picks: [], music: [])

    assert_nil @project.music_track
    assert @project.rendered?, @project.settings["finish"].inspect
    assert_match "narration only", @project.settings.dig("finish", "note")
  end

  test "a failed render is shown with its reason" do
    finish(render: ->(project) { project.update!(status: "media_ready", render_error: "ffmpeg failed: bad image") })

    assert_equal "failed", @project.settings.dig("finish", "step")
    assert_equal "The render failed: ffmpeg failed: bad image", @project.settings.dig("finish", "error")
  end

  test "every tone has hand-picked music with a licence the app accepts" do
    Project::MUSIC_QUERIES.each_key do |tone|
      picks = Media::MusicPicks.for(tone)
      assert_operator picks.size, :>=, 1, tone
      picks.each do |pick|
        assert pick.audio_url.start_with?("https://upload.wikimedia.org/"), pick.title
        assert_match(/\A(CC BY|CC BY-SA|Public domain)/, pick.license, pick.title)
      end
    end
  end
end
