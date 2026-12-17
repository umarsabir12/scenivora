class VoicesController < ApplicationController
  before_action :set_project
  before_action :require_script
  before_action :refuse_while_rendering, only: %i[create confirm]

  # The Voice step: the narration voices beside the speed rail, with the generated voice
  # (Generate, Confirm, Continue) below.
  def show
    @track = @project.voice_track || @project.build_voice_track(voice_name: default_voice, speed: @project.default_voice_speed)
    @samples = VoiceSample.where(voice_name: Ai::SpeechGenerator::VOICES.keys).index_by(&:voice_name)
  end

  # Generates the narration. Also used for "Regenerate" and "Retry" (which send no params and reuse the stored settings).
  # Makes the voice. A ready voice of this script with the same voice and speed is kept (it would
  # cost the same again for the same narration) unless the user asks for a new take (again=1):
  # project 37's voice was made twice this way.
  def create
    track = @project.voice_track || @project.build_voice_track(speed: @project.default_voice_speed)
    same = track.ready? && !track.stale_for?(@project.latest_script)
    track.assign_attributes(voice_settings)
    track.voice_name ||= default_voice
    track.speed ||= @project.default_voice_speed
    if same && !track.changed? && params[:again] != "1"
      return redirect_to(project_voice_path(@project), notice: "This voice is already made from this script, with this voice and speed.")
    end
    track.status = :pending
    track.error = nil
    track.confirmed_at = nil
    track.save!
    # The voice made here is the video's narrator, so Finish my video keeps it instead of making
    # (and paying for) it again in the storyboard pop-up's voice.
    @project.update!(voice_name: track.voice_name)

    GenerateVoiceJob.perform_later(track)
    redirect_to project_voice_path(@project)
  rescue ActiveRecord::RecordInvalid => e
    redirect_to project_voice_path(@project), alert: e.record.errors.full_messages.to_sentence
  end

  def confirm
    track = @project.voice_track

    if track.nil? || !track.ready?
      redirect_to project_voice_path(@project), alert: "Generate a voice before confirming it."
    elsif track.stale_for?(@project.latest_script)
      redirect_to project_voice_path(@project), alert: "The script changed since this voice was generated. Regenerate it first."
    elsif @project.storyboard?
      @project.confirm_voice!
      redirect_to project_render_path(@project), notice: "Voice confirmed. Next: music and render."
    else
      track.update!(confirmed_at: Time.current)
      redirect_to project_scenes_path(@project), notice: "Voice confirmed. Next: scenes."
    end
  end

  private
    def set_project
      @project = current_user.projects.find(params[:project_id])
    end

    def require_script
      return if @project.voice_available?

      redirect_to project_scenes_path(@project), alert: "Approve the storyboard before choosing a voice."
    end

    # The render reads the voice file; replacing it mid-render breaks the video.
    def refuse_while_rendering
      if @project.rendering?
        redirect_to project_voice_path(@project), alert: "The video is rendering. Change the voice when it's done."
      elsif @project.finishing?
        redirect_to project_scenes_path(@project), alert: "Your video is being finished. Change the voice when it's done."
      end
    end

    def default_voice
      @project.narrator
    end

    def voice_settings
      params.fetch(:audio_track, {}).permit(:voice_name, :speed)
    end
end
