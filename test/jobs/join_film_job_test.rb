require "test_helper"

class JoinFilmJobTest < ActiveJob::TestCase
  # Fake ffmpeg: each conformed take is its bytes tagged with the size; the film is the parts joined.
  class FakeFfmpeg
    attr_reader :sizes

    def initialize(error: nil)
      @error = error
      @sizes = []
    end

    def film_clip(input_path, output_path, width:, height:)
      raise @error if @error

      @sizes << [ width, height ]
      File.binwrite(output_path, File.binread(input_path))
      output_path
    end

    def concat(part_paths, output_path)
      File.binwrite(output_path, part_paths.map { |path| File.binread(path) }.join("|"))
      output_path
    end

    def duration_ms(_path) = 15_000
  end

  setup do
    @user = users(:one)
    @film = Film.start!(@user)
    @film.shots.create!(duration: 10, prompt: "Two")
  end

  def ready_take(shot, bytes)
    @user.creations.create!(kind: "video", film_shot: shot, model_key: @film.model_key, prompt: "x", status: "ready",
                            options: @film.take_options(shot.duration)).tap do |take|
      take.file.attach(io: StringIO.new(bytes), filename: "take.mp4", content_type: "video/mp4")
    end
  end

  def run_job(ffmpeg)
    with_stubbed_new(Media::Ffmpeg, ffmpeg) { JoinFilmJob.perform_now(@film) }
  end

  test "joins the chosen takes in shot order at the film's size" do
    first, second = @film.shots.to_a
    ready_take(second, "SECOND")
    picked = ready_take(first, "FIRST")
    ready_take(first, "NEWER")
    first.update!(take: picked)
    @film.update!(status: :joining)
    ffmpeg = FakeFfmpeg.new

    run_job(ffmpeg)

    @film.reload
    assert @film.ready?
    assert_equal "FIRST|SECOND", @film.file.download
    assert_equal [ @film.frame_size ] * 2, ffmpeg.sizes, "the film engine's size for its quality and shape"
    assert_equal [ 1280, 720 ], @film.frame_size
    assert_equal 15_000, @film.duration_ms
  end

  test "an ffmpeg error marks the film failed with the reason" do
    @film.shots.each { |shot| ready_take(shot, "X") }
    @film.update!(status: :joining)

    run_job(FakeFfmpeg.new(error: Media::Ffmpeg::Error.new("ffmpeg failed: bad clip")))

    assert @film.reload.failed?
    assert_equal "ffmpeg failed: bad clip", @film.error
    assert_not @film.file.attached?
  end

  test "a film that isn't waiting to be joined is left alone" do
    run_job(FakeFfmpeg.new)

    assert @film.reload.draft?
  end
end
