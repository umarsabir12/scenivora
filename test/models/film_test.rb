require "test_helper"

class FilmTest < ActiveSupport::TestCase
  # Fake ffmpeg: the "last frame" is the scene fixture.
  class FakeFfmpeg
    attr_reader :frames_from

    def last_frame(video_path, output_path)
      @frames_from = video_path
      FileUtils.cp(Rails.root.join("test/fixtures/files/scene.png"), output_path)
    end
  end

  setup do
    @user = users(:one)
    @film = Film.start!(@user)
  end

  def take_for(shot, status: "ready")
    @user.creations.create!(kind: "video", film_shot: shot, model_key: @film.model_key, prompt: shot.prompt.presence || "A shot",
                            status: status, options: @film.take_options(shot.duration)).tap do |take|
      take.file.attach(io: StringIO.new("MP4"), filename: "take.mp4", content_type: "video/mp4") if status == "ready"
    end
  end

  test "a new film has the first engine, the default look and one shot of its shortest length" do
    assert_equal "Untitled film", @film.title
    assert_equal "runware-flux-3-video", @film.model_key
    assert_equal({ "style" => "cinematic", "shape" => "landscape", "resolution" => "720p", "sound" => true }, @film.options)
    assert_equal [ 5 ], @film.shots.map(&:duration)
    assert_equal [ 1280, 704 ], @film.frame_size
  end

  test "a take costs what the same clip costs in Video studio" do
    shot = @film.shots.first
    shot.update!(duration: 10)

    assert_equal 340, shot.credits
    assert_equal 340, @film.credits_to_finish
  end

  test "changing engine moves each shot and the quality to what the new engine offers" do
    @film.shots.first.update!(duration: 20)
    @film.shots.create!(duration: 5)

    assert @film.change_settings!(model_key: "runware-minimax-h3-lite", options: { "resolution" => "720p", "sound" => "0" })

    @film.reload
    assert_equal "768p", @film.resolution
    assert_not @film.sound?
    assert_equal [ 15, 5 ], @film.shots.map(&:duration)
  end

  test "an unknown engine or look is refused" do
    assert_not @film.change_settings!(model_key: "nope", options: {})
    assert_not Film.find(@film.id).change_settings!(model_key: @film.model_key, options: { "style" => "neon" })
    assert_equal "runware-flux-3-video", @film.reload.model_key
  end

  test "the take in the film is the one picked, or else the newest finished one" do
    shot = @film.shots.first
    first = take_for(shot)
    second = take_for(shot)
    take_for(shot, status: "processing")

    assert_equal second, shot.reload.chosen_take
    shot.update!(take: first)
    assert_equal first, shot.reload.chosen_take
    assert @film.reload.joinable?
  end

  test "shots swap places up and down, and the first can't move up" do
    second = @film.shots.create!(duration: 5, prompt: "Two")
    first = @film.shots.first

    second.move!(-1)
    assert_equal [ second, first ], @film.reload.shots.to_a
    second.reload.move!(-1)
    assert_equal [ second, first ], @film.reload.shots.to_a
  end

  test "a continuing shot starts from the last frame of the take before it" do
    first = @film.shots.first
    take = take_for(first)
    second = @film.shots.create!(duration: 5, prompt: "The rider turns", continues: true)
    ffmpeg = FakeFfmpeg.new

    attributes = @film.reload.shots.last.take_attributes(ffmpeg: ffmpeg)

    assert_equal second, attributes[:film_shot]
    assert_includes Creation::START_IMAGE_TYPES, attributes[:input_image].content_type
    assert ffmpeg.frames_from.present?
    assert_equal({ "style" => "cinematic", "shape" => "landscape", "resolution" => "720p", "sound" => true, "duration" => 5 }, attributes[:options])
    assert_not second.waiting_on_previous?
    take.update!(status: "failed")
    assert second.reload.waiting_on_previous?
  end
end
