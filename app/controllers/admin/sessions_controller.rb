# Admin sign in and out (/admin/sign_in), in the admin layout.
class Admin::SessionsController < Devise::SessionsController
  layout "admin"
  rate_limit to: 10, within: 3.minutes, only: :create,
    with: -> { redirect_to new_admin_session_path, alert: "Too many sign-in attempts. Try again later." }

  private
    def after_sign_out_path_for(_scope)
      new_admin_session_path
    end
end
