# The public Privacy, Terms and Contact pages, linked from the landing pages' footer. Google asks for a
# privacy policy before it verifies an app that uses YouTube's upload scope, and so do payment providers.
# The contact address comes from CONTACT_EMAIL in .env, so no address is written into the code.
class LegalController < ApplicationController
  skip_before_action :authenticate_user!
  layout "landing"

  def privacy
  end

  def terms
  end

  def contact
    @email = ENV["CONTACT_EMAIL"].presence
  end
end
