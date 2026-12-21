class Users::RegistrationsController < Devise::RegistrationsController
  # SIGNUPS=closed (production, for now): accounts are made with `bin/rails "users:password[email]"`.
  prepend_before_action :require_open_signups, only: %i[new create]

  rate_limit to: 5, within: 10.minutes, only: :create,
    with: -> { redirect_to new_user_registration_path, alert: "Too many sign-up attempts. Try again later." }

  private
    def require_open_signups
      redirect_to new_user_session_path, alert: "Sign-ups are closed for now." if ENV["SIGNUPS"] == "closed"
    end
end
