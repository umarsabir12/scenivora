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
    # Most tests price takes on FLUX, the most expensive engine; a new film starts on Wan (below).
    @film.update!(model_key: "runware-flux-3-video")
  end

  def take_for(shot, status: "ready")
    @user.creations.create!(kind: "video", film_shot: shot, model_key: @film.model_key, prompt: shot.prompt.presence || "A shot",
                            status: status, options: @film.take_options(shot.duration)).tap do |take|
      take.file.attach(io: StringIO.new("MP4"), filename: "take.mp4", content_type: "video/mp4") if status == "ready"
    end
  end

  test "a new film starts on Balanced (Wan 3.0), the default look and one shot of its shortest length" do
    film = Film.start!(@user)
    assert_equal "Untitled film", film.title
    assert_equal "runware-wan-3", film.model_key
    assert_equal({ "style" => "cinematic", "shape" => "landscape", "resolution" => "720p", "sound" => true }, film.options)
    assert_equal [ 5 ], film.shots.map(&:duration)
    assert_equal [ 1280, 720 ], film.frame_size
  end

  test "opening Direct multiple clips again reuses an untouched film instead of making another" do
    film = Film.open_for(@user)
    assert film.untouched?
    assert_equal film, Film.open_for(@user)

    film.shots.first.update!(prompt: "A rider at dawn")
    assert_not film.reload.untouched?
    assert_not_equal film, Film.open_for(@user)
  end

  test "the film lists shots whose take is only a draft, and what a final take of every shot costs" do
    shot = @film.shots.first
    draft = take_for(shot)
    draft.update!(options: draft.options.merge("draft" => true))
    assert_equal [ shot ], @film.reload.draft_shots

    take_for(shot)
    assert_empty @film.reload.draft_shots
    assert_equal shot.credits, @film.credits_for_all_final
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
    second = @film.shots.create!(duration: 5, prompt: "The rider turns", start_source: "previous")
    ffmpeg = FakeFfmpeg.new

    attributes = @film.reload.shots.last.take_attributes(ffmpeg: ffmpeg)

    assert_equal second, attributes[:film_shot]
    assert_includes Creation::START_IMAGE_TYPES, attributes[:input_image].content_type
    assert ffmpeg.frames_from.present?
    assert_equal({ "style" => "cinematic", "shape" => "landscape", "resolution" => "720p", "sound" => true, "duration" => 5, "draft" => false },
                 attributes[:options])
    assert_not second.waiting_on_previous?
    take.update!(status: "failed")
    assert second.reload.waiting_on_previous?
  end

  test "a draft take is the cheapest engine at 480p, a final take the shot's engine at the film's quality" do
    shot = @film.shots.first
    shot.update!(duration: 20)

    model, options = shot.take_settings(draft: true)
    assert_equal "runware-minimax-h3-lite", model.key
    assert_equal({ "duration" => 15, "resolution" => "480p", "sound" => false, "draft" => true }, options.slice("duration", "resolution", "sound", "draft"))
    assert_equal 75, shot.credits(draft: true)
    assert_equal 680, shot.credits
  end

  test "a shot's own engine moves its length to one the engine offers, and falls back to the film's" do
    shot = @film.shots.first
    shot.update!(model_key: "runware-veo-3-1-fast")

    assert_equal 6, shot.duration
    model, options = shot.take_settings
    assert_equal [ "runware-veo-3-1-fast", "720p" ], [ model.key, options["resolution"] ]

    shot.update!(model_key: "")
    assert_nil shot.model_key
    assert_equal @film.model, shot.engine
    assert_not FilmShot.find(shot.id).update(model_key: "nope")
  end

  test "the film uses a starred take, else the newest final take before any draft" do
    shot = @film.shots.first
    final = take_for(shot)
    draft = take_for(shot)
    draft.update!(options: draft.options.merge("draft" => true))

    assert_equal final, shot.reload.chosen_take
    shot.update!(take: draft)
    assert_equal draft, shot.reload.chosen_take
  end

  test "a shot can start from its own picture" do
    shot = @film.shots.first
    shot.update!(start_image: { io: File.open(file_fixture("scene.png")), filename: "start.png", content_type: "image/png" }, start_source: "image")

    assert_equal shot.start_image.blob, shot.take_attributes[:input_image]
    assert_not FilmShot.find(shot.id).update(start_image: { io: StringIO.new("hi"), filename: "notes.txt", content_type: "text/plain" })
  end
end
