# Publish's "Upload to YouTube": sends the rendered video to one of the user's connected channels,
# private or scheduled (UploadToYoutubeJob). Never public.
class YoutubeUploadsController < ApplicationController
  before_action :set_project

  def create
    channel = current_user.youtube_channels.find_by(id: params[:channel_id])
    publish_at = scheduled_time

    if !(@project.rendered? && @project.video.attached?)
      redirect_to project_render_path(@project), alert: @project.render_needed_message
    elsif channel.nil?
      redirect_to project_publish_path(@project), alert: "Choose a connected channel."
    elsif params[:privacy] == "scheduled" && (publish_at.nil? || publish_at < 15.minutes.from_now)
      redirect_to project_publish_path(@project), alert: "Choose a publish time at least 15 minutes from now."
    elsif @project.settings.dig("youtube_upload", "status") == "uploading"
      redirect_to project_publish_path(@project), notice: "The video is already uploading."
    elsif @project.settings.dig("youtube_upload", "status") == "done" && params[:again] != "1"
      # A second click once sent a second copy to the channel; a new upload needs the confirmed again=1.
      redirect_to project_publish_path(@project), alert: "This video is already on YouTube. Confirm to upload a second copy."
    else
      publish_at = nil unless params[:privacy] == "scheduled"
      @project.merge_settings!({ "youtube_upload" => { "status" => "uploading", "channel" => channel.title,
                                                       "publish_at" => publish_at&.iso8601 }.compact })
      UploadToYoutubeJob.perform_later(@project, channel, publish_at&.iso8601, params[:synthetic] == "1")
      redirect_to project_publish_path(@project), notice: "Uploading to #{channel.title}. This page updates when it's done."
    end
  end

  private
    def set_project
      @project = current_user.projects.find(params[:project_id])
    end

    # The browser sends the chosen time as UTC (publish_at_utc, set by youtube-upload); without
    # JavaScript the local field is read in the app's time zone.
    def scheduled_time
      value = params[:publish_at_utc].presence || params[:publish_at].presence
      value && Time.zone.parse(value)
    rescue ArgumentError
      nil
    end
end
