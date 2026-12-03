require "test_helper"

# A job whose worker died is marked failed, never run again: Project#recover_stopped_work! turns the
# step it left "running" into a failure with Try again, and gives back credits for AI work once.
class ProjectStoppedWorkTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user = users(:one)
    @project = @user.projects.create!(prompt: "The Wright brothers", tone: "documentary", target_length_minutes: 3)
  end

  def stopped(record, **changes)
    record.update_columns(updated_at: 5.minutes.ago, **changes)
  end

  test "Create video with no job left becomes failed" do
    stopped(@project, settings: { "production" => { "step" => "pictures" }, "production_run" => { "id" => "r1", "done" => [ "script" ] } })

    @project.recover_stopped_work!

    assert_equal "failed", @project.reload.production_step
    assert_equal Project::STOPPED, @project.settings.dig("production", "error")
    assert_not @project.working?
  end

  test "work with its job still queued is left alone" do
    stopped(@project, settings: { "production" => { "step" => "writing" } })
    ProduceVideoJob.perform_later(@project, "r1")

    @project.recover_stopped_work!

    assert_equal "writing", @project.reload.production_step
  end

  test "work that changed a moment ago is left alone, its job may be about to start" do
    @project.update!(settings: { "finish" => { "step" => "voice" } })

    @project.recover_stopped_work!

    assert @project.reload.finishing?
  end

  test "a stopped Finish fails and a stopped render goes back to the last video" do
    stopped(@project, status: "rendering", settings: { "finish" => { "step" => "render" } })

    @project.recover_stopped_work!

    @project.reload
    assert_equal "failed", @project.settings.dig("finish", "step")
    assert @project.media_ready?
    assert_equal Project::STOPPED, @project.render_error
  end

  test "a stopped opening clip and AI image give their credits back once" do
    scene = @project.scenes.create!(position: 1, text: "x", start_ms: 0, duration_ms: 5_000)
    stopped(scene, ai_status: "generating", ai_credits: 3)
    stopped(@project, settings: { "hook" => { "status" => "generating", "credits" => 40 } })

    assert_difference -> { @user.reload.credits_balance }, 43 do
      @project.recover_stopped_work!
      @project.reload.recover_stopped_work!
    end
    assert_equal "failed", scene.reload.ai_status
    assert_equal "failed", @project.settings.dig("hook", "status")
  end

  test "Try again after a stop goes on with the same run, so the script isn't written again" do
    @project.update!(settings: { "production" => { "step" => "failed" }, "production_run" => { "id" => "r1", "done" => [ "script" ] } })

    @project.start_production!(resume: true)

    assert_equal({ "id" => "r1", "done" => [ "script" ] }, @project.reload.settings["production_run"])
    assert_enqueued_with(job: ProduceVideoJob, args: [ @project, "r1" ])
  end
end
