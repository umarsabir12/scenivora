require "test_helper"

class LegalControllerTest < ActionDispatch::IntegrationTest
  test "visitors see the privacy, terms and contact pages, linked from every public page's footer" do
    { privacy_url => /Your data/, terms_url => /terms of use/, contact_url => /Talk to a person/ }.each do |url, heading|
      get url
      assert_response :success
      assert_select "body.landing"
      assert_select "h1", text: heading
    end

    [ root_url, youtube_landing_url, pricing_url, privacy_url ].each do |url|
      get url
      [ privacy_path, terms_path, contact_path ].each { |path| assert_select ".foot a[href=?]", path }
    end
  end

  test "the privacy page names the YouTube access the app asks for and Google's Limited Use policy" do
    get privacy_url

    assert_match "upload videos", response.body
    assert_match "read your channel", response.body
    assert_match "Limited Use", response.body
    assert_select "a[href='https://developers.google.com/terms/api-services-user-data-policy']"
    assert_select "a[href='https://www.youtube.com/t/terms']"
    assert_select "a[href='https://policies.google.com/privacy']"
    assert_equal 2, Youtube::Oauth::SCOPES.size, "the privacy page describes two YouTube scopes: update it"
  end

  test "the contact page shows CONTACT_EMAIL when it's set, and no broken link when it isn't" do
    with_contact_email("help@example.com") do
      get contact_url
      assert_select ".legal-email a[href='mailto:help@example.com']", text: "help@example.com"
    end

    with_contact_email(nil) do
      get contact_url
      assert_select ".legal-email a", count: 0
    end
  end

  private
    def with_contact_email(value)
      before = ENV["CONTACT_EMAIL"]
      value ? ENV["CONTACT_EMAIL"] = value : ENV.delete("CONTACT_EMAIL")
      yield
    ensure
      before ? ENV["CONTACT_EMAIL"] = before : ENV.delete("CONTACT_EMAIL")
    end
end
