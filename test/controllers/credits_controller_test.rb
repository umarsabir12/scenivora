require "test_helper"

class CreditsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    sign_in @user
  end

  test "shows the balance, the prices from the app's settings and the history, newest first" do
    project = @user.projects.create!(prompt: "Tesla's last years", tone: "dramatic", target_length_minutes: 3)
    @user.grant_credits!(40, reason: "manual_grant")
    @user.charge_credits!(CreditPricing.ai_image, reason: "ai_image", project: project)

    get credits_url

    assert_response :success
    assert_select "[data-testid=credits-page-balance]", text: /#{@user.reload.credits_balance}/
    assert_select "[data-testid=credit-prices] li", text: /AI image.*#{CreditPricing.ai_image}\s+credits/m
    assert_select "[data-testid=credit-prices] li", text: /AI thumbnail/
    assert_select "[data-testid=credit-prices] li", text: /Standard voice.*Kokoro 82M.*per 1,000 characters/m
    assert_select "[data-testid=credit-prices] li", text: /Balanced.*Wan 3\.0.*per second · 720p\s+20\s+credits/m
    assert_select "[data-testid=credit-totals]", text: /Spent\s+−#{CreditPricing.ai_image}.*Added\s+\+40/m
    rows = css_select("[data-testid=credit-history] tbody tr").map(&:text)
    assert_equal 2, rows.size
    assert_match "AI image", rows.first
    assert_match project.title, rows.first
    assert_match "Credits added", rows.last
  end

  test "names refunds in words" do
    @user.grant_credits!(5, reason: "ai_image_refund")

    get credits_url

    assert_select "td", text: /Refund: AI image failed/
  end

  test "needs a signed-in user" do
    sign_out @user

    get credits_url

    assert_redirected_to new_user_session_url
  end

  test "the sidebar's balance warns when credits run low" do
    get credits_url
    assert_select "#sidebar a[href=?]", credits_path, text: /Running low/

    @user.grant_credits!(CreditsHelper::LOW_BALANCE, reason: "manual_grant")
    get credits_url
    assert_select "#sidebar", text: /Running low/, count: 0
    assert_select "#sidebar a[aria-current=page]", text: "Credits"
  end
end
