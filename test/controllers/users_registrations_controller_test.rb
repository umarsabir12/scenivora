require "test_helper"

class UsersRegistrationsControllerTest < ActionDispatch::IntegrationTest
  test "sign-up page is public" do
    get new_user_registration_url

    assert_response :success
  end

  test "signing up creates an account, signs the user in, and opens the dashboard" do
    assert_difference -> { User.count }, 1 do
      post user_registration_url, params: {
        user: { email: "new.creator@example.com", password: "password123", password_confirmation: "password123" }
      }
    end

    assert_redirected_to root_url
    follow_redirect!
    assert_response :success
  end

  test "invalid sign-up re-renders the form with errors" do
    assert_no_difference -> { User.count } do
      post user_registration_url, params: {
        user: { email: "bad", password: "short", password_confirmation: "mismatch" }
      }
    end

    assert_response :unprocessable_entity
    assert_select "[role='alert'] li", minimum: 2
  end

  test "closed sign-ups send visitors to sign in and make no account" do
    ENV["SIGNUPS"] = "closed"

    get new_user_registration_url
    assert_redirected_to new_user_session_url

    assert_no_difference -> { User.count } do
      post user_registration_url, params: {
        user: { email: "new.creator@example.com", password: "password123", password_confirmation: "password123" }
      }
    end
    assert_redirected_to new_user_session_url
  ensure
    ENV.delete("SIGNUPS")
  end

  test "signed-in dashboard shows the credit balance placeholder" do
    sign_in users(:one)

    get root_url

    assert_response :success
    # Only the sidebar shows it; the top bar has no balance.
    assert_select "#sidebar [data-testid='credits-balance']", text: "0"
    assert_select "header [data-testid='credits-balance']", count: 0
  end

  test "signed-in home is the New video form" do
    sign_in users(:one)

    get root_url

    assert_response :success
    assert_select "form[action='#{projects_path}']"
  end
end
