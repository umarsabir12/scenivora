# YouTube channels the user connected: connect one through Google's sign-in, see each one's insights,
# disconnect.
# Uploading from the Publish step uses these.
class YoutubeChannelsController < ApplicationController
  def index
    @channels = current_user.youtube_channels.order(:title)
    @configured = oauth.configured?
  end

  # The channel's insights: lifetime totals, the chosen period's analytics and recent uploads.
  def show
    @channel = current_user.youtube_channels.find(params[:id])
    @days = params[:days].to_i.presence_in(Youtube::Insights::RANGES) || 28
    @report = Youtube::Insights.new(oauth: oauth).call(@channel, days: @days)
  rescue Youtube::Error => e
    Rails.logger.warn("YouTube insights failed for channel #{@channel&.id}: #{e.message}")
    @error = e.message
  end

  # Sends the user to Google's consent page. The state ties Google's answer to this session.
  def connect
    return redirect_to youtube_channels_path, alert: "YouTube sign-in isn't set up on this server yet." unless oauth.configured?

    session[:youtube_oauth_state] = state = SecureRandom.urlsafe_base64(24)
    redirect_to oauth.authorize_url(redirect_uri: youtube_callback_url, state: state), allow_other_host: true
  end

  def callback
    expected = session.delete(:youtube_oauth_state)
    return redirect_to youtube_channels_path, alert: "Connecting was cancelled." if params[:error].present?
    unless expected && ActiveSupport::SecurityUtils.secure_compare(expected, params[:state].to_s)
      return redirect_to youtube_channels_path, alert: "That sign-in link expired. Please connect again."
    end

    tokens = oauth.exchange(code: params[:code].to_s, redirect_uri: youtube_callback_url)
    if tokens.refresh_token.blank?
      return redirect_to youtube_channels_path, alert: "Google didn't give a lasting login. Please connect again."
    end

    channels = oauth.channels(tokens.access_token)
    return redirect_to youtube_channels_path, alert: "That Google account has no YouTube channel." if channels.empty?

    channels.each do |channel|
      current_user.youtube_channels.find_or_initialize_by(channel_id: channel.id)
                  .update!(title: channel.title, thumbnail_url: channel.thumbnail_url,
                           refresh_token: tokens.refresh_token, scopes: tokens.scopes)
    end
    redirect_to youtube_channels_path, notice: "Connected #{channels.map(&:title).to_sentence}."
  rescue Youtube::Error => e
    Rails.logger.warn("YouTube connect failed for user #{current_user.id}: #{e.message}")
    redirect_to youtube_channels_path, alert: "Couldn't connect the channel. #{e.message}"
  end

  # Forgets the channel, and revokes the login at Google unless another connected channel uses it.
  def destroy
    channel = current_user.youtube_channels.find(params[:id])
    shared = current_user.youtube_channels.where.not(id: channel.id).any? { |other| other.refresh_token == channel.refresh_token }
    begin
      oauth.revoke(channel.refresh_token) unless shared
    rescue Youtube::Error => e
      Rails.logger.warn("YouTube revoke failed for channel #{channel.id}: #{e.message}")
    end
    channel.destroy!
    redirect_to youtube_channels_path, notice: "Disconnected #{channel.title}."
  end

  private
    def oauth
      @oauth ||= Youtube::Oauth.new
    end
end
