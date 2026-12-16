require "test_helper"

class ProjectCostCapTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @user.grant_credits!(50, reason: "manual_grant")
    @project = @user.projects.create!(prompt: "Grain ships to Ireland", tone: "documentary", target_length_minutes: 3)
    @scene = @project.scenes.create!(position: 1, text: "Ships leave the port.", start_ms: 0, duration_ms: 5_000)
  end

  def spend(usd)
    @project.api_usages.create!(provider: "openai", operation: "research", units: 1, cost_usd: BigDecimal(usd))
  end

  test "the cap is 50 cents a project" do
    assert_equal BigDecimal("0.50"), Project::COST_CAP_USD
  end

  test "queues an AI image under the cap; refuses one that would pass it, without charging credits" do
    spend("0.40")
    assert @scene.start_ai_image!(@user, "Ships at dawn")

    other = @project.scenes.create!(position: 2, text: "The crowd waits.", start_ms: 5_000, duration_ms: 5_000)
    spend("0.093")
    balance = @user.reload.credits_balance
    error = assert_raises(Project::OverBudget) { other.start_ai_image!(@user, "A crowd on the dock") }

    assert_equal "This AI image skipped: this video has spent $0.49 of its $0.50 limit.", error.message
    assert_equal balance, @user.reload.credits_balance
    assert_not other.reload.ai_generating?
  end

  test "work already queued counts against the cap" do
    spend("0.43")
    @project.merge_settings!({ "hook" => { "status" => "generating" } })

    assert_raises(Project::OverBudget) { @scene.start_ai_image!(@user, "Ships at dawn") }
  end

  test "a step about to run stops once the cap is spent" do
    spend("0.49")
    assert_nothing_raised { @project.check_budget!("The script") }

    spend("0.01")
    assert_raises(Project::OverBudget) { @project.check_budget!("The script") }
  end

  test "the opening clip and thumbnail say why they were skipped" do
    spend("0.50")
    @project.merge_settings!({ "ai_thumbnail" => true })

    assert_match "limit", @project.start_ai_thumbnail!.to_s
    assert_not_equal "generating", @project.settings.dig("thumbnail", "status")
  end
end
