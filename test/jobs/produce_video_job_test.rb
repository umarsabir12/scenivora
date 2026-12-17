require "test_helper"

class ProduceVideoJobTest < ActiveJob::TestCase
  SCRIPT = "In December 1922 HMS Calypso reached Corfu.\n\nA baby prince was carried aboard in a fruit box.\n\n" \
           "The family sailed for Brindisi.\n\nThey settled at Saint-Cloud near Paris.".freeze

  # Stands in for ScriptWriter: saves a fixed script, or fails.
  class FakeWriter
    def initialize(error: nil)
      @error = error
    end

    def write(project)
      raise @error if @error

      project.scripts.create!(body: SCRIPT, version: project.next_script_version)
    end

    def research(_project) = nil
  end

  setup do
    @user = users(:one)
    @user.update!(credits_balance: 100)
    @project = @user.projects.create!(prompt: "Prince Philip's escape", tone: "dramatic", target_length_minutes: 3,
                                      settings: { "production" => { "step" => "writing" } })
    @searches = 0
  end

  # The picture search marks the scenes given as needing an AI image and the rest as checked.
  def produce(writer: FakeWriter.new, needs_ai: [ 2, 4 ])
    searches = 0
    find = lambda do |project|
      searches += 1
      project.scenes.each do |scene|
        scene.update!(media_check: needs_ai.include?(scene.position) ? "ai_suggested" : "verified",
                      plan: { "visual_intent" => "Shot #{scene.position}" })
      end
    end
    with_stubbed_new(ScriptWriter, writer) do
      with_stubbed_method(FindSceneImagesJob, :perform_now, find) do
        ProduceVideoJob.perform_now(@project)
      end
    end
    @searches = searches
  end

  test "writes the script, lays it out as scenes, finds pictures and starts AI images where needed" do
    produce

    @project.reload
    assert @project.script_ready?
    assert @project.storyboard?
    assert_equal "done", @project.production_step
    assert_equal 1, @searches
    scenes = @project.scenes.to_a
    assert_equal 4, scenes.size
    assert_equal "In December 1922 HMS Calypso reached Corfu.", scenes.first.text
    assert_equal [ 0, 2_710 ], scenes.first(2).map(&:start_ms)
    assert_equal [ 2, 4 ], scenes.select(&:ai_generating?).map(&:position)
    clip_credits = Project.hook_format(CreationModels.find_video(Project::HOOK_ENGINE_KEY), 5).last
    assert_equal 100 - 2 * CreditPricing.ai_image - clip_credits, @user.reload.credits_balance
    assert_enqueued_jobs 2, only: GenerateSceneImageJob
    assert_enqueued_jobs 1, only: GenerateHookJob
  end

  # Stands in for Board::Storyboard, counting its plans.
  class FakeBoard
    attr_reader :plans

    def initialize
      @plans = 0
    end

    def plan!
      @plans += 1
    end
  end

  test "a teaching board is planned instead of finding pictures: no AI images, no opening clip" do
    @project.update!(settings: @project.settings.merge("ai_look" => Project::BOARD_LOOK, "image_mode" => "ai_all"))
    board = FakeBoard.new

    with_stubbed_new(Board::Storyboard, board) { produce }

    @project.reload
    assert @project.script_ready?
    assert_equal "done", @project.production_step
    assert_equal 1, board.plans
    assert_equal 0, @searches
    assert_equal 100, @user.reload.credits_balance
    assert_no_enqueued_jobs only: [ GenerateSceneImageJob, GenerateHookJob ]
  end

  # Stands in for Ai::PeriodLook, counting its calls.
  class FakePeriodLook
    attr_reader :calls

    def initialize(error: nil)
      @error = error
      @calls = 0
    end

    def call(topic:, research:)
      @calls += 1
      raise @error if @error

      Ai::PeriodLook::Result.new(text: "Greece, December 1922. Anyone in view wears naval dark blue. Nothing modern.",
                                 total_tokens: 600, cost_usd: BigDecimal("0.0002"))
    end
  end

  test "with research, the period's look is written once and goes into every AI picture's prompt" do
    @project.merge_settings!({ "research" => { "facts" => [ "HMS Calypso evacuated the family in December 1922." ] } })
    looks = FakePeriodLook.new
    with_stubbed_new(Ai::PeriodLook, looks) { produce }

    @project.reload
    assert_equal "Greece, December 1922. Anyone in view wears naval dark blue. Nothing modern.", @project.period_look
    assert_equal BigDecimal("0.0002"), @project.api_usages.find_by!(operation: "period_look").cost_usd
    assert_equal "Shot 2 Greece, December 1922. No people in view. Nothing modern.",
                 @project.scenes.find_by(position: 2).suggested_ai_prompt

    with_stubbed_new(Ai::PeriodLook, looks) { ProduceVideoJob.new.send(:write_period_look, @project) }
    assert_equal 1, looks.calls, "kept once written"
  end

  test "a modern topic gets no period look" do
    @project.update!(prompt: "The two-minute morning routine for a tight lower back")
    @project.merge_settings!({ "research" => { "facts" => [ "Gentle stretching can ease stiffness after sleep." ] } })
    looks = FakePeriodLook.new
    with_stubbed_new(Ai::PeriodLook, looks) { ProduceVideoJob.new.send(:write_period_look, @project) }

    assert_equal 0, looks.calls
    assert_nil @project.reload.period_look
  end

  test "a failed period look leaves the pictures to be made as before, and a drawn look needs none" do
    @project.merge_settings!({ "research" => { "facts" => [ "The family left Corfu in 1922." ] } })
    with_stubbed_new(Ai::PeriodLook, FakePeriodLook.new(error: Ai::Error.new("down"))) { produce }
    assert_nil @project.reload.period_look
    assert_equal "done", @project.production_step

    drawn = FakePeriodLook.new
    @project.update!(ai_look: "stickman")
    with_stubbed_new(Ai::PeriodLook, drawn) { ProduceVideoJob.new.send(:write_period_look, @project) }
    assert_equal 0, drawn.calls
  end

# Stands in for Ai::CastNotes, counting its calls.
class FakeCastNotes
  attr_reader :calls

  def initialize(error: nil)
    @error = error
    @calls = 0
  end

  def call(topic:, scenes:, research: nil)
    @calls += 1
    raise @error if @error

    Ai::CastNotes::Result.new(people: [ { "name" => "Prince Philip", "also_called" => [ "Philip" ], "looks" => "a fair-haired baby boy" } ],
                              total_tokens: 900, cost_usd: BigDecimal("0.0003"))
  end
end

test "how the scenes' real people look is written once, its cost recorded, and a new storyboard writes it again" do
  cast = FakeCastNotes.new
  with_stubbed_new(Ai::CastNotes, cast) { produce }

  @project.reload
  assert_equal "a fair-haired baby boy", @project.cast.first["looks"]
  assert_equal BigDecimal("0.0003"), @project.api_usages.find_by!(operation: "cast_notes").cost_usd
  with_stubbed_new(Ai::CastNotes, cast) { ProduceVideoJob.new.send(:write_cast, @project) }
  assert_equal 1, cast.calls, "kept once written"

  ProduceVideoJob.new.send(:build_storyboard, @project)
  assert_empty @project.reload.cast
end

test "a video that hides faces gets no cast notes, and a failed call leaves the pictures to be made as before" do
  hidden = FakeCastNotes.new
  @project.update!(prompt: "Umar ibn al-Khattab (RA) enters Jerusalem")
  with_stubbed_new(Ai::CastNotes, hidden) { produce }
  assert_equal 0, hidden.calls

  @project.update!(prompt: "Prince Philip's escape")
  @project.merge_settings!(remove: [ "cast" ])
  with_stubbed_new(Ai::CastNotes, FakeCastNotes.new(error: Ai::Error.new("down"))) { ProduceVideoJob.new.send(:write_cast, @project) }
  assert_not @project.reload.settings.key?("cast")
end

  # Counts the scripts written, for the re-run tests.
  class CountingWriter < FakeWriter
    attr_reader :writes

    def write(project)
      @writes = @writes.to_i + 1
      super
    end
  end

  test "Create video gives each run an id, and a run that isn't the latest stops at once" do
    @project.update!(settings: {})
    assert_enqueued_jobs 1, only: ProduceVideoJob do
      @project.start_production!
    end
    run = @project.reload.settings.dig("production_run", "id")
    assert run.present?
    assert_enqueued_with(job: ProduceVideoJob, args: [ @project, run ])

    writer = CountingWriter.new
    with_stubbed_new(ScriptWriter, writer) { ProduceVideoJob.perform_now(@project, "an-older-run") }
    assert_nil writer.writes
    assert_equal "writing", @project.reload.production_step, "the newer run is left alone"
  end

  test "a run re-run after a worker restart skips the script and scenes it already made" do
    @project.update!(settings: {})
    @project.start_production!
    run = @project.reload.settings.dig("production_run", "id")
    writer = CountingWriter.new
    find = ->(project) { project.scenes.each { |scene| scene.update!(media_check: "verified") } }

    with_stubbed_new(ScriptWriter, writer) do
      with_stubbed_method(FindSceneImagesJob, :perform_now, find) do
        ProduceVideoJob.perform_now(@project, run)
        scene_ids = @project.scenes.reload.pluck(:id)
        ProduceVideoJob.perform_now(@project, run)
        assert_equal scene_ids, @project.scenes.reload.pluck(:id), "the scenes were not built again"
      end
    end

    assert_equal 1, writer.writes, "the script was written once"
    assert_equal 1, @project.scripts.count
    assert_equal "done", @project.reload.production_step
  end

  test "a new storyboard needs a new voice" do
    track = @project.create_voice_track!(kind: "voice", voice_name: "sarah", speed: 1.0, confirmed_at: Time.current)

    produce

    assert_nil track.reload.confirmed_at
  end

  test "AI images are capped, and stop when the credits run out, with a note" do
    @user.update!(credits_balance: CreditPricing.ai_image)

    produce

    @project.reload
    assert_equal [ 2 ], @project.scenes.select(&:ai_generating?).map(&:position)
    assert_equal "1 scene still needs an AI image (not enough credits). No opening clip: not enough credits.",
                 @project.settings.dig("production", "note")
    assert_equal 0, @user.reload.credits_balance
  end

  test "every scene without a fitting picture gets an AI image, with no cap" do
    count = 20
    @user.grant_credits!(count * CreditPricing.ai_image, reason: "test")
    long_script = (1..count).map { |n| "Shot #{n} shows HMS Calypso at sea." }.join("\n\n")
    writer = FakeWriter.new
    writer.define_singleton_method(:write) { |project| project.scripts.create!(body: long_script, version: 1) }

    produce(writer: writer, needs_ai: (1..count).to_a)

    # Scene 1 waits for the opening clip; every other scene gets its AI image.
    generating = @project.reload.scenes.select(&:ai_generating?).map(&:position)
    assert_equal (2..count).to_a, generating
    assert_nil @project.settings.dig("production", "note")
    assert_enqueued_jobs 1, only: GenerateHookJob
  end

  test "when the opening clip can't be paid for, the storyboard says so" do
    @user.update!(credits_balance: CreditPricing.ai_image)

    produce(needs_ai: [ 1, 2 ])

    assert_equal [ 2 ], @project.reload.scenes.select(&:ai_generating?).map(&:position)
    assert_equal "No opening clip: not enough credits.", @project.settings.dig("production", "note")
  end

  test "when credits run out, the rest wait and the storyboard says why" do
    @user.update!(credits_balance: CreditPricing.ai_image)

    produce

    assert_equal [ 2 ], @project.reload.scenes.select(&:ai_generating?).map(&:position)
    assert_equal "1 scene still needs an AI image (not enough credits). No opening clip: not enough credits.",
                 @project.settings.dig("production", "note")
  end

  test "tells the user when the brief's story couldn't be verified" do
    @project.update!(settings: @project.settings.merge("research" => { "story_check" => { "status" => "unverified", "note" => "No source names the women." } }))
    @user.update!(credits_balance: 1_000)

    produce(needs_ai: [])

    assert_equal "The story in your brief couldn't be verified, so the script tells it as a story, not as fact. No source names the women.",
                 @project.reload.settings.dig("production", "note")
  end

  test "when writing fails, the run is marked failed and the project stays a draft" do
    produce(writer: FakeWriter.new(error: Ai::Error.new("Text generation failed: quota")))

    @project.reload
    assert_equal "failed", @project.production_step
    assert_equal ProduceVideoJob::FAILED, @project.settings.dig("production", "error")
    assert @project.draft?
    assert_equal 0, @searches
  end

  test "says so when the AI provider is out of credit" do
    produce(writer: FakeWriter.new(error: Ai::OutOfCredits.new("Text generation failed: 429")))

    assert_equal ProduceVideoJob::OUT_OF_CREDITS, @project.reload.settings.dig("production", "error")
    assert_equal "writing", @project.settings.dig("production", "failed_at")
  end

  test "start_production! starts one run at a time" do
    @project.update!(status: :script_ready, settings: {})

    assert_enqueued_jobs 1, only: ProduceVideoJob do
      @project.start_production!
      @project.start_production!
    end
    assert @project.draft?
    assert @project.producing?
  end

  test "every video gets a 5-second opening clip at 480p on MiniMax (until DeepInfra has a balance), charged and queued" do
    @user.update!(credits_balance: 1_000)
    @project.update!(ai_thumbnail: "1")

    produce(needs_ai: [ 1, 2 ])

    @project.reload
    assert_equal "runware-minimax-h3-lite", Project::HOOK_ENGINE_KEY
    assert_equal [ 2 ], @project.scenes.select(&:ai_generating?).map(&:position)
    first = @project.scenes.first
    assert_operator first.duration_ms, :<=, 5_000, "a short first scene"
    seconds, quality, hook_credits = Project.hook_format(CreationModels.find_video(Project::HOOK_ENGINE_KEY), 5)
    assert_equal [ 5, "480p" ], [ seconds, quality ]
    assert_equal 1_000 - CreditPricing.ai_image * 2 - hook_credits, @user.reload.credits_balance
    assert_enqueued_with(job: GenerateHookJob, args: [ @project, Project::HOOK_ENGINE_KEY, 5, "480p", hook_credits ])
    assert_enqueued_jobs 1, only: GenerateThumbnailJob
    assert_equal "generating", @project.settings.dig("hook", "status")
    assert_equal "generating", @project.settings.dig("thumbnail", "status")
  end

  test "scene 1 is kept under 4.5 seconds, so it fits the 5-second opening clip" do
    @project.update!(target_length_minutes: "short")
    opening = "In December 1936 a king gave up the throne of an empire, and he did it on the radio."
    writer = FakeWriter.new
    writer.define_singleton_method(:write) { |project| project.scripts.create!(body: "#{opening}\n\nThe crown passed on.", version: 1) }
    @user.update!(credits_balance: 1_000)

    produce(writer: writer, needs_ai: [])

    first = @project.reload.scenes.first
    assert_operator first.duration_ms, :<=, 4_500
    assert_enqueued_with(job: GenerateHookJob, args: [ @project, Project::HOOK_ENGINE_KEY, 5, "480p",
                                                       Project.hook_format(CreationModels.find_video(Project::HOOK_ENGINE_KEY), 5).last ])
  end

  test "a long first paragraph is split so scene 1's narration fits the opening clip" do
    long_opening = "In December 1936 a king gave up the throne of an empire, and he did it on the radio. " \
                   "He spoke for less than seven minutes, and Britain listened in silence across every city and village. " \
                   "Then he left the country that same night."
    writer = FakeWriter.new
    writer.define_singleton_method(:write) { |project| project.scripts.create!(body: "#{long_opening}\n\nThe crown passed to his brother.", version: 1) }

    produce(writer: writer, needs_ai: [])

    first = @project.reload.scenes.first
    assert_operator first.duration_ms, :<=, Project::HOOK_MAX_SECONDS * 1000 - Project::HOOK_MARGIN_MS
    assert first.text.start_with?("In December 1936")
    assert_equal "#{long_opening} The crown passed to his brother.", @project.scenes.map(&:text).join(" ")
  end

  # Stands in for PictureCatalog, recording the order of the steps with the writer's.
  class FakeCatalog
    def initialize(steps) = @steps = steps

    def build(project)
      @steps << :catalog
      project.merge_settings!({ "catalog" => [ { "id" => "m1", "usable" => true } ] })
    end

    def assign(project)
      @steps << [ :assign, project.scenes.count ]
    end
  end

  test "a long video of real pictures researches, gathers its pictures, then writes, then gives scenes their pictures" do
    steps = []
    writer = FakeWriter.new
    writer.define_singleton_method(:research) { |_project| steps << :research }
    writer.define_singleton_method(:write) { |project| steps << :script && project.scripts.create!(body: SCRIPT, version: 1) }
    find = ->(_project) { steps << :search }

    with_stubbed_new(PictureCatalog, FakeCatalog.new(steps)) do
      with_stubbed_new(ScriptWriter, writer) do
        with_stubbed_method(FindSceneImagesJob, :perform_now, find) { ProduceVideoJob.perform_now(@project) }
      end
    end

    assert_equal [ :research, :catalog, :script, [ :assign, 4 ], :search ], steps
    assert_equal "done", @project.reload.production_step
  end

  test "a Short or an all-AI video is written first as before, and an older catalog is dropped" do
    [ -> { @project.update!(target_length_minutes: "short") }, -> { @project.update!(target_length_minutes: 3, image_mode: "ai_all") } ].each do |change|
      change.call
      @project.merge_settings!({ "catalog" => [ { "id" => "m1", "usable" => true } ], "catalog_key" => "k1" })
      steps = []

      with_stubbed_new(PictureCatalog, FakeCatalog.new(steps)) { produce }

      assert_empty steps
      assert_nil @project.reload.settings["catalog"]
      assert_nil @project.settings["catalog_key"]
    end
  end
end
