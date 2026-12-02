# The Publish step: download the video and thumbnail, and write the YouTube details. The same panel
# sits on the Render page, so saving or writing details returns to whichever page sent the form.
class PublishController < ApplicationController
  before_action :set_project
  before_action :require_rendered

  def show
  end

  def update
    return make_ai_thumbnail if params[:make] == "ai_thumbnail"

    details = params.expect(project: %i[yt_title yt_description yt_tags yt_category])
    details[:yt_tags] = details[:yt_tags].to_s.split(",").map(&:squish).reject(&:empty?)

    if @project.update(details)
      redirect_back_or_to project_publish_path(@project), notice: "Details saved."
    else
      redirect_back_or_to project_publish_path(@project), alert: @project.errors.full_messages.to_sentence
    end
  end

  def generate
    if @project.settings["metadata_generating"]
      return redirect_back_or_to(project_publish_path(@project), notice: "The details are already being written.")
    end

    @project.merge_settings!({ "metadata_generating" => true }, remove: [ "metadata_error" ])
    GenerateMetadataJob.perform_later(@project)
    redirect_back_or_to project_publish_path(@project), notice: "Writing the YouTube details..."
  end

  # SRT captions to upload to YouTube as a caption track.
  def captions
    words = Captions::WordTimings.new(@project.voice_track, @project.latest_script).words
    send_data Captions::Srt.new(words).to_s, filename: "#{@project.title.parameterize.first(60)}.srt",
                                             type: "application/x-subrip", disposition: "attachment"
  end

  private
    # The AI thumbnail is made here, once the video has its title, rather than on the new-video form.
    # Making another replaces the last one.
    def make_ai_thumbnail
      if @project.settings.dig("thumbnail", "status") == "generating"
        return redirect_back_or_to(project_publish_path(@project), notice: "The AI thumbnail is already being made.")
      end

      @project.update!(ai_thumbnail: true)
      note = @project.start_ai_thumbnail!
      flash_type = note ? :alert : :notice
      redirect_back_or_to project_publish_path(@project), flash_type => note || "Making the AI thumbnail..."
    end

    def set_project
      @project = current_user.projects.find(params[:project_id])
    end

    # The current video stays publishable while a re-render runs.
    def require_rendered
      ready = (@project.rendered? || @project.rendering?) && @project.video.attached?
      redirect_to project_render_path(@project), alert: @project.render_needed_message unless ready
    end
end
