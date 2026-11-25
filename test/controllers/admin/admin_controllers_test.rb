require "test_helper"

class Admin::AdminControllersTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:one)
    @admin.update!(admin: true)
    @user = users(:two)
  end

  test "only admins see the Admin dashboard; everyone else gets a 404" do
    sign_in @user
    [ admin_root_path, admin_users_path, admin_user_path(@admin), admin_projects_path, admin_jobs_path ].each do |path|
      get path
      assert_response :not_found, path
    end
    assert_no_difference -> { @user.reload.credits_balance } do
      post credits_admin_user_path(@user), params: { amount: 500 }
    end
    assert_response :not_found

    get projects_path
    assert_select "nav a[href=?]", admin_root_path, count: 0
  end

  test "the dashboard shows spend against the budget, users, projects and the newest projects" do
    project = @user.projects.create!(title: "The Last Stand", prompt: "Thermopylae", tone: "documentary", target_length_minutes: 3)
    @user.api_usages.create!(provider: "openai", operation: "script", cost_usd: BigDecimal("0.03"), project: project)
    @user.api_usages.create!(provider: "runware", operation: "ai_hook", cost_usd: BigDecimal("1.20"))
    sign_in @admin

    get admin_root_path

    assert_response :success
    assert_select "nav a[href=?]", admin_root_path, text: "Admin"
    assert_select "p", text: "$1.23"
    assert_select "p", text: /of the \$1\.00 daily budget/
    assert_select "td", text: "Ai hook"
    assert_select "##{dom_id(project, :admin)}", text: /The Last Stand.*#{Regexp.escape(@user.email)}.*\$0\.030/m
    assert_select "p", text: "The job queue isn't available here."
  end

  test "an admin adds and removes a user's credits, never below zero, and it shows in their history" do
    sign_in @admin
    start = @user.credits_balance

    post credits_admin_user_path(@user), params: { amount: "150" }
    assert_equal start + 150, @user.reload.credits_balance
    assert_equal "admin_grant", @user.credit_transactions.last.reason

    post credits_admin_user_path(@user), params: { amount: "-100000" }
    assert_equal 0, @user.reload.credits_balance
    assert_equal [ "admin_removal", -(start + 150) ], @user.credit_transactions.last.values_at(:reason, :amount)

    post credits_admin_user_path(@user), params: { amount: "lots" }
    assert_match "whole number", flash[:alert]

    get admin_user_path(@user)
    assert_select "td", text: "Credits removed by Scenivora"
  end

  test "an admin makes another user an admin, but can't remove their own" do
    sign_in @admin

    patch admin_admin_user_path(@user), params: { admin: "1" }
    assert @user.reload.admin?
    patch admin_admin_user_path(@user), params: { admin: "0" }
    assert_not @user.reload.admin?

    patch admin_admin_user_path(@admin), params: { admin: "0" }
    assert @admin.reload.admin?
    assert_equal "You can't remove your own admin.", flash[:alert]
  end

  test "a user's AI cost counts costs on their projects and studio results, not just their own" do
    project = @user.projects.create!(title: "A Short", prompt: "x", tone: "documentary", target_length_minutes: 3)
    ApiUsage.create!(provider: "openai", operation: "script", cost_usd: BigDecimal("0.40"), project: project)
    ApiUsage.create!(provider: "openai", operation: "enhance_prompt", cost_usd: BigDecimal("0.05"), user: @user)
    ApiUsage.create!(provider: "openai", operation: "script", cost_usd: BigDecimal("9"), user: @admin)
    sign_in @admin

    get admin_user_path(@user)
    assert_select "p", text: "$0.450"
    get admin_users_path
    assert_select "##{dom_id(@user, :admin)} td", text: "$0.450"
  end

  test "users and projects are listed for every user, and projects filter by status" do
    mine = @admin.projects.create!(title: "Admin's own", prompt: "x", tone: "documentary", target_length_minutes: 3)
    theirs = @user.projects.create!(title: "Someone's draft", prompt: "y", tone: "documentary", target_length_minutes: 3)
    theirs.update!(status: :rendered)
    sign_in @admin

    get admin_users_path
    assert_select "##{dom_id(@admin, :admin)}", text: /Admin/
    assert_select "##{dom_id(@user, :admin)}"

    get admin_projects_path(status: "rendered")
    assert_select "##{dom_id(theirs, :admin)}"
    assert_select "##{dom_id(mine, :admin)}", 0
  end
end
