require "test_helper"

class DirectFilmJobTest < ActiveJob::TestCase
  # Fake planner: records the call and returns the plan, or raises.
  class FakePlanner
    attr_reader :args

    def initialize(shots: [], error: nil)
      @shots = shots
      @error = error
    end

    def call(**args)
      raise @error if @error

      @args = args
      Ai::FilmPlanner::Result.new(title: "The Ghost Ship", shots: @shots, total_tokens: 4_000, cost_usd: BigDecimal("0.008"))
    end
  end

  setup do
    @user = users(:one)
    @captain = @user.characters.create!(name: "Old Captain", description: "A grey-bearded captain",
                                        picture: { io: StringIO.new("\xFF\xD8jpeg".b), filename: "c.jpg", content_type: "image/jpeg" })
    @film = Film.direct!(@user, brief: "A lighthouse keeper sees a ghost ship.", seconds: 30, model_key: "runware-wan-3",
                                options: { "style" => "watercolor", "shape" => "portrait", "resolution" => "1080p", "sound" => false },
                                test_first: true, characters: [ @captain ])
  end

  def shot(narration, prompt, duration, character: nil, continues: false)
    Ai::FilmPlanner::Shot.new(narration: narration, prompt: prompt, duration: duration, character: character, continues: continues)
  end

  test "Start saves the settings and queues the plan, charging nothing" do
    assert_equal({ "seconds" => 30, "test_first" => true, "character_ids" => [ @captain.id ], "step" => "planning" }, @film.agent)
    assert_equal "A lighthouse keeper sees a ghost ship.", @film.brief
    assert_equal({ "style" => "watercolor", "shape" => "portrait", "resolution" => "1080p", "sound" => false }, @film.options)
    assert_enqueued_with(job: DirectFilmJob, args: [ @film ])
    assert_empty @film.shots
  end

  test "writes the planned shots with the film's settings, its characters and where each starts" do
    planner = FakePlanner.new(shots: [ shot("The storm came.", "A lighthouse in a storm.", 5),
                                       shot("He climbed.", "Old Captain climbs a stair.", 10, character: "Old Captain", continues: true),
                                       shot("He reached the top.", "Old Captain at the lamp.", 5, character: "Old Captain", continues: true),
                                       shot("Then he saw it.", "A ship of light.", 5, continues: false) ])

    assert_difference -> { @user.api_usages.where(operation: "film_plan").count } do
      with_stubbed_new(Ai::FilmPlanner, planner) { DirectFilmJob.perform_now(@film) }
    end

    @film.reload
    assert_equal "planned", @film.agent_step
    assert_equal "The Ghost Ship", @film.title
    assert_equal({ brief: "A lighthouse keeper sees a ghost ship.", seconds: 30, durations: [ 5, 10, 15, 20, 30 ],
                   characters: [ { "name" => "Old Captain", "description" => "A grey-bearded captain" } ] }, planner.args)
    shots = @film.shots.to_a
    assert_equal [ "The storm came.", "He climbed.", "He reached the top.", "Then he saw it." ], shots.map(&:narration)
    assert_equal [ 5, 10, 5, 5 ], shots.map(&:duration)
    assert_equal [ nil, @captain, @captain, nil ], shots.map(&:character)
    # The captain's first shot gets its own start picture (drawn with his pictures) though it
    # carries on in the same place; his next one starts from the last frame.
    assert_equal %w[image image previous image], shots.map(&:start_source)
    assert shots.all? { |entry| entry.model_key == "runware-wan-3" && entry.settings == { "style" => "watercolor", "resolution" => "1080p", "sound" => false } }
  end

  test "a failed plan says why and leaves the film without shots" do
    with_stubbed_new(Ai::FilmPlanner, FakePlanner.new(error: Ai::Error.new("Film planner returned no shots"))) { DirectFilmJob.perform_now(@film) }

    @film.reload
    assert_equal "failed", @film.agent_step
    assert_equal "Film planner returned no shots", @film.agent["error"]
    assert_empty @film.shots
  end

  test "does nothing for a film that isn't waiting for its plan" do
    @film.update!(agent: @film.agent.merge("step" => "planned"))
    planner = FakePlanner.new(error: RuntimeError.new("should not be called"))

    with_stubbed_new(Ai::FilmPlanner, planner) { DirectFilmJob.perform_now(@film) }

    assert_equal "planned", @film.reload.agent_step
  end
end
