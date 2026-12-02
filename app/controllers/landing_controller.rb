# The public pages for signed-out visitors: the home page at "/" (everything Scenivora makes: video
# clips, images, voice-overs and YouTube videos) and the YouTube page at "/youtube" (faceless YouTube
# videos from one sentence). Signed in, "/" is the user's projects and "/youtube" their channels
# (config/routes.rb).
class LandingController < ApplicationController
  skip_before_action :authenticate_user!
  layout "landing"

  def home
  end

  def show
  end
end
