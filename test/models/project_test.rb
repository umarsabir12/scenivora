require "test_helper"

class ProjectTest < ActiveSupport::TestCase
  setup do
    @project = users(:one).projects.create!(
      prompt: "How the Roman aqueducts still shape modern cities",
      tone: "documentary",
      target_length_minutes: 5
    )
  end

  test "time_step! records how long a step took, adds up repeated steps, and returns the block's value" do
    assert_equal :done, @project.time_step!("script") { :done }
    @project.time_step!("ai_images", add: true) { nil }
    @project.time_step!("ai_images", add: true) { nil }
    assert_raises(RuntimeError) { @project.time_step!("render") { raise "boom" } }

    timings = @project.reload.settings["timings"]
    assert_equal %w[ai_images render script], timings.keys.sort
    assert timings.values.all? { |seconds| seconds.is_a?(Numeric) && seconds >= 0 }
  end

  test "a teaching board: no AI image credits up front, no picture catalog, and its AI pictures are whiteboard sketches" do
    project = users(:one).projects.build(prompt: "Dice", target_length_minutes: 5, image_mode: "ai_all", ai_look: Project::BOARD_LOOK)

    assert project.board?
    assert_equal "Teaching board", project.look_options[Project::BOARD_LOOK]
    assert_equal 0, project.all_ai_credits
    assert_not project.media_first?
    assert_equal "whiteboard", project.image_look
    assert_equal "whiteboard", project.ai_hook_look
    assert_equal "photo", users(:one).projects.build(ai_look: "photo").image_look
  end

  test "points out the narration's numbers that the research doesn't give" do
    @project.scenes.create!(position: 1, text: "Tandey was born in 1891 and died at 100.", start_ms: 0, duration_ms: 5_000)
    assert_empty @project.numbers_not_in_research

    @project.merge_settings!({ "research" => { "facts" => [ "Tandey was born on 30 August 1891." ],
                                               "uncertain" => [ "Not confirmed by two sources: he spared 1 soldier." ] } })
    assert_equal [ "100" ], @project.numbers_not_in_research
  end

  test "the card picture skips a clip with no poster frame, like the AI hook" do
    hook = @project.scenes.create!(position: 1, text: "Hook.", start_ms: 0, duration_ms: 4_000)
    clip = hook.images.build(provider: "ai", media_type: "video", credit: "AI video", license: "AI video", selected: true)
    clip.file.attach(io: StringIO.new("hook mp4"), filename: "hook.mp4", content_type: "video/mp4")
    clip.save!
    assert_nil @project.cover_image

    second = @project.scenes.create!(position: 2, text: "Then.", start_ms: 4_000, duration_ms: 4_000)
    picture = second.images.create!(provider: "wikipedia", image_url: "https://upload.wikimedia.org/car.jpg", selected: true)
    assert_equal picture, @project.reload.cover_image
  end

  test "defaults the title from the prompt when none is given" do
    assert_equal "How the Roman aqueducts still shape modern cities", @project.title
  end

  test "a default title keeps the whole brief up to the limit, and cuts a longer one at a word" do
    brief = "Jackie Robinson and Branch Rickey: the meeting that broke baseball's color line in 1945"
    assert_equal brief, users(:one).projects.create!(prompt: brief, tone: "documentary", target_length_minutes: 3).title

    long = users(:one).projects.create!(prompt: "word " * 40, tone: "documentary", target_length_minutes: 3).title
    assert_operator long.length, :<=, Project::TITLE_MAX
    assert long.end_with?("word…")
  end

  test "starts as a draft" do
    assert @project.draft?
  end

  test "requires a prompt, a known tone, and a target length between 3 and 10 minutes" do
    project = users(:one).projects.build(prompt: "", tone: "silly", target_length_minutes: 11)

    assert_not project.valid?
    assert project.errors[:prompt].any?
    assert project.errors[:tone].any?
    assert project.errors[:target_length_minutes].any?
  end

  test "instructions are optional but capped" do
    project = users(:one).projects.build(prompt: "Tides", tone: "casual", target_length_minutes: 3)
    assert project.valid?

    project.instructions = "x" * (Project::MAX_INSTRUCTIONS + 1)
    assert_not project.valid?
    assert project.errors.of_kind?(:instructions, :too_long)
  end

  test "rejects target lengths below 3 minutes" do
    @project.target_length_minutes = 2

    assert_not @project.valid?
  end

  test "status only accepts the defined pipeline states" do
    assert_equal %w[draft script_ready voice_ready scenes_ready media_ready rendering rendered],
      Project.statuses.keys
    @project.status = "published"

    assert_not @project.valid?
  end

  test "the target word count follows the length" do
    assert_equal 5 * 155, @project.target_word_count
  end

  test "a project saved with a replaced voice is read by its replacement, and re-made on the next render" do
    @project.merge_settings!({ "voice_name" => "ash", "storyboard" => true })

    assert_equal "michael", @project.voice_name
    assert_equal "michael", @project.narrator
  end

  test "latest script is the highest version and next version increments" do
    assert_nil @project.latest_script
    assert_equal 1, @project.next_script_version

    @project.scripts.create!(body: "First draft", version: 1)
    @project.scripts.create!(body: "Second draft", version: 2)

    assert_equal 2, @project.latest_script.version
    assert_equal 3, @project.next_script_version
  end

  test "reads the production step from settings" do
    assert_not @project.producing?

    @project.update!(settings: { "production" => { "step" => "pictures" } })
    assert @project.producing?

    @project.update!(settings: { "production" => { "step" => "done" } })
    assert_not @project.producing?
  end

  test "a storyboard's steps: voice after approval, music after the voice" do
    @project.update!(settings: { "storyboard" => true }, status: :script_ready)
    assert_not @project.voice_available?
    assert_not @project.music_available?

    @project.scenes_ready!
    assert @project.voice_available?
    assert_not @project.music_available?

    @project.voice_ready!
    assert @project.music_available?
  end

  test "after a storyboard edit the script follows the scenes, times are estimated and the voice is redone" do
    @project.update!(settings: { "storyboard" => true }, status: :voice_ready)
    @project.scripts.create!(body: "Old.", version: 1)
    @project.scenes.create!(position: 2, text: "#{"word " * 15}end.", start_ms: 0, duration_ms: 9_000)
    @project.scenes.create!(position: 3, text: "Short.", start_ms: 9_000, duration_ms: 9_000)
    track = @project.create_voice_track!(kind: "voice", voice_name: "sarah", speed: 1.0, confirmed_at: Time.current)

    @project.storyboard_changed!

    @project.reload
    assert_equal "#{"word " * 15}end.\n\nShort.", @project.latest_script.body
    assert_equal [ [ 1, 0, 6_194 ], [ 2, 6_194, 2_000 ] ], @project.scenes.map { |s| [ s.position, s.start_ms, s.duration_ms ] }
    assert_nil track.reload.confirmed_at
    assert @project.script_ready?
  end

  test "destroying a project destroys its scripts and usage" do
    @project.scripts.create!(body: "Narration", version: 1)
    @project.api_usages.create!(provider: "openai", operation: "script", units: 10, cost_usd: 0)

    assert_difference "Script.count", -1 do
      assert_difference "ApiUsage.count", -1 do
        @project.destroy!
      end
    end
  end

  test "merge_settings! keeps what another copy of the project saved meanwhile" do
    @project.merge_settings!({ "hook" => { "status" => "generating" }, "thumbnail" => { "status" => "generating" } })
    thumbnail_job = Project.find(@project.id)
    hook_job = Project.find(@project.id)

    thumbnail_job.merge_settings!({ "thumbnail" => { "status" => "done" } })
    hook_job.merge_settings!({ "hook" => { "status" => "done" } }, remove: [ "missing" ], status: :script_ready)

    settings = @project.reload.settings
    assert_equal "done", settings.dig("thumbnail", "status"), "the hook job's older copy must not undo the thumbnail"
    assert_equal "done", settings.dig("hook", "status")
    assert @project.script_ready?
  end

  test "a paragraph split into two scenes shares its voice part, each scene starting on its first word" do
    @project.update!(settings: { "storyboard" => true })
    @project.scripts.create!(body: "Tariq is famous for a fire that never happened.\n\nThe story says his ships burned.", version: 1)
    texts = [ "Tariq is famous for a fire that never", "happened.", "The story says his ships burned." ]
    texts.each_with_index { |text, index| @project.scenes.create!(position: index + 1, text: text, start_ms: index * 2_000, duration_ms: 2_000) }
    @project.create_voice_track!(kind: "voice", voice_name: "puck", speed: 1.0, duration_ms: 8_000,
                                 timings: [ { "text" => "Tariq is famous for a fire that never happened.", "start_ms" => 0, "end_ms" => 4_300 },
                                            { "text" => "The story says his ships burned.", "start_ms" => 4_300, "end_ms" => 8_000 } ])

    @project.time_scenes_from_voice!

    starts = @project.scenes.reload.map(&:start_ms)
    assert_equal 0, starts.first
    assert_in_delta 3_500, starts.second, 300, "\"happened.\" starts when it is spoken"
    assert_equal 4_300, starts.third, "the next sentence's picture comes with its sentence (project 56 was 1.9 s late)"
    assert_equal [ starts.second, 4_300 - starts.second, 3_700 ], @project.scenes.map(&:duration_ms)
  end

  test "scenes whose words aren't the voice's have their estimates scaled to it" do
    @project.update!(settings: { "storyboard" => true })
    @project.scripts.create!(body: "One two.\n\nThree four.", version: 1)
    [ "One", "two.", "Edited words." ].each_with_index do |text, index|
      @project.scenes.create!(position: index + 1, text: text, start_ms: index * 1_000, duration_ms: 1_000)
    end
    @project.create_voice_track!(kind: "voice", voice_name: "puck", speed: 1.0, duration_ms: 6_000,
                                 timings: [ { "text" => "One two.", "start_ms" => 0, "end_ms" => 3_000 },
                                            { "text" => "Three four.", "start_ms" => 3_000, "end_ms" => 6_000 } ])

    @project.time_scenes_from_voice!

    assert_equal [ 0, 2_000, 4_000 ], @project.scenes.reload.map(&:start_ms)
  end
end
