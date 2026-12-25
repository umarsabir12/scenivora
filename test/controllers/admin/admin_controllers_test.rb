require "test_helper"

class Admin::AdminControllersTest < ActionDispatch::IntegrationTest
  setup do
    @admin = Admin.create!(email: "boss@scenivora.test", password: "a-long-admin-password")
    @user = users(:two)
  end

  test "the dashboard needs an admin sign-in; a signed-in user is sent to it like anyone else" do
    sign_in @user
    [ admin_root_path, admin_analytics_path, admin_users_path, admin_user_path(@user), admin_projects_path, admin_jobs_path ].each do |path|
      get path
      assert_redirected_to new_admin_session_path, path
    end
    assert_no_difference -> { @user.reload.credits_balance } do
      post credits_admin_user_path(@user), params: { amount: 500 }
    end
    assert_redirected_to new_admin_session_path
  end

  test "an admin signs in on the admin page, apart from users, and signs out back to it" do
    get new_admin_session_path
    assert_response :success
    assert_select "h1", "Sign in"
    assert_select "aside", 0, "no user-app sidebar"

    post admin_session_path, params: { admin: { email: "BOSS@scenivora.test ", password: "a-long-admin-password" } }
    assert_redirected_to admin_root_path
    follow_redirect!
    assert_select "nav[aria-label=Admin] a", text: "Analytics"
    assert_select "a[href=?]", credits_path, 0, "no user-app links"

    get projects_path
    assert_redirected_to new_user_session_path, "an admin isn't signed in to the user app"

    delete destroy_admin_session_path
    assert_redirected_to new_admin_session_path
    get admin_root_path
    assert_redirected_to new_admin_session_path
  end

  test "there's no admin sign-up or password reset" do
    get "/admin/sign_up"
    assert_response :not_found
    get "/admin/password/new"
    assert_response :not_found
  end

  test "the dashboard shows spend against the budget, users, projects and the newest projects" do
    project = @user.projects.create!(title: "The Last Stand", prompt: "Thermopylae", tone: "documentary", target_length_minutes: 3)
    @user.api_usages.create!(provider: "openai", operation: "script", cost_usd: BigDecimal("0.03"), project: project)
    @user.api_usages.create!(provider: "runware", operation: "ai_hook", cost_usd: BigDecimal("1.20"))
    sign_in @admin

    get admin_root_path

    assert_response :success
    assert_select "nav[aria-label=Admin] a[aria-current=page]", "Dashboard"
    assert_select "p", text: "$1.23"
    assert_select "p", text: /of the \$1\.00 daily budget/
    assert_select "td", text: "Ai hook"
    assert_select "##{dom_id(project, :admin)}", text: /The Last Stand.*#{Regexp.escape(@user.email)}.*\$0\.030/m
    assert_select "p", text: "The job queue isn't available here."
  end

  test "the top bar links to the server status page beside the app, and shows none where there is none" do
    sign_in @admin

    get admin_root_path
    assert_select "a", text: /Server/, count: 0

    begin
      ENV["APP_HOST"] = "scenivora.test"
      get admin_root_path
    ensure
      ENV.delete("APP_HOST")
    end
    assert_select "a[href=?][target=_blank]", "https://status.scenivora.test", text: /Server/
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

  test "analytics shows the last 30 days day by day, how far projects get, and who costs the most" do
    project = @user.projects.create!(title: "A Short", prompt: "The Spartans at Thermopylae", tone: "documentary", target_length_minutes: 3)
    project.update!(status: :rendered)
    ApiUsage.create!(provider: "openai", operation: "script", cost_usd: BigDecimal("0.40"), project: project)
    @user.charge_credits!(25, reason: "ai_image") if @user.credits_balance >= 25
    sign_in @admin

    get admin_analytics_path

    assert_response :success
    assert_select "h2", text: /AI spend\s+budget \$1\.00/
    assert_select "table.sr-only caption", text: "Sign-ups"
    assert_select "li", text: /Rendered\s+1/
    assert_select "dd", text: "$0.400"
    assert_select "a[href=?]", admin_user_path(@user), text: @user.email
  end

  test "a user's AI cost counts costs on their projects and studio results, not just their own" do
    project = @user.projects.create!(title: "A Short", prompt: "The Spartans at Thermopylae", tone: "documentary", target_length_minutes: 3)
    ApiUsage.create!(provider: "openai", operation: "script", cost_usd: BigDecimal("0.40"), project: project)
    ApiUsage.create!(provider: "openai", operation: "enhance_prompt", cost_usd: BigDecimal("0.05"), user: @user)
    ApiUsage.create!(provider: "openai", operation: "script", cost_usd: BigDecimal("9"), user: users(:one))
    sign_in @admin

    get admin_user_path(@user)
    assert_select "p", text: "$0.450"
    get admin_users_path
    assert_select "##{dom_id(@user, :admin)} td", text: "$0.450"
  end

  test "users and projects are listed for every user, and projects filter by status" do
    mine = users(:one).projects.create!(title: "Someone else's", prompt: "The Spartans at Thermopylae", tone: "documentary", target_length_minutes: 3)
    theirs = @user.projects.create!(title: "Someone's draft", prompt: "y", tone: "documentary", target_length_minutes: 3)
    theirs.update!(status: :rendered, settings: theirs.settings.merge("timings" => { "to_storyboard" => 95.4, "research" => 12.2, "scene_plan" => 61 }))
    sign_in @admin

    get admin_users_path
    assert_select "##{dom_id(users(:one), :admin)}"
    assert_select "##{dom_id(@user, :admin)}"

    get admin_projects_path(status: "rendered")
    assert_select "##{dom_id(theirs, :admin)} td[title=?]", "Research 12 s · Scene plan 1 min 1 s", text: "1 min 35 s"
    assert_select "##{dom_id(mine, :admin)}", 0
  end
end
