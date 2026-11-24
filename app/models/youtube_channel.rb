# A YouTube channel the user connected. The refresh token is Google's lasting login for it,
# encrypted at rest; Youtube::Oauth turns it into a short-lived access token when needed.
class YoutubeChannel < ApplicationRecord
  belongs_to :user

  encrypts :refresh_token

  validates :channel_id, :title, :refresh_token, presence: true
  validates :channel_id, uniqueness: { scope: :user_id }

  def url = "https://www.youtube.com/channel/#{channel_id}"
end
