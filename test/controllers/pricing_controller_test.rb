require "test_helper"

class PricingControllerTest < ActionDispatch::IntegrationTest
  test "visitors see the pricing page with the app's own prices and no dollar amounts" do
    get pricing_url

    assert_response :success
    assert_select "body.landing"
    assert_select "h1", text: /Pay in credits/
    assert_select ".nav-links a[aria-current=page][href=?]", pricing_path, text: "Pricing"
    assert_select ".price-table td", text: "#{CreditPricing.ai_image} credits per image"
    assert_select ".price-table td", text: "1 credit per 1,000 characters"
    assert_select ".free-list li", count: CreditsHelper::FREE_ITEMS.size
    assert_select "a[href=?]", new_user_registration_path
    assert_no_match(/\$\d/, response.body)
  end

  test "the landing page's top menu has a Pricing tab" do
    get root_url

    assert_select ".nav-links a[href=?]", pricing_path, text: "Pricing"
  end
end
