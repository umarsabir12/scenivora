# The Storyboard step: each scene's narration and picture, made by "Create video" and edited here
# before the voice. (Older projects split their confirmed narration into scenes here instead.)
class ScenesController < ApplicationController
  before_action :set_project
  # Nothing that changes the storyboard or starts a run while the storyboard is made, the video
  # finished or rendered; Rewrite and Approve also wait for AI images and the opening clip.
  before_action :refuse_while_working, only: %i[rewrite approve finish generate_suggested create narrator]
  before_action :refuse_while_busy, only: %i[rewrite approve]

  def show
    @scenes = @project.scenes.includes(images: { file_attachment: :blob }).to_a
    @track = @project.voice_track
    @current_scene = @scenes.find { |scene| scene.id == params[:scene].to_i } ||
                     @scenes.find { |scene| scene.selected_image.nil? } || @scenes.first
    @source = params[:source].presence_in(%w[video ai]) || "commons"
  end

  # Charges for and starts an AI image in every scene where one is suggested, all or nothing.
  def generate_suggested
    scenes = @project.scenes.select { |scene| scene.ai_suggested? && !scene.ai_generating? }
    return redirect_to(project_scenes_path(@project), alert: "No scenes are waiting for an AI image.") if scenes.empty?

    @project.update!(ai_look: params[:look]) if params[:look].present?
    total = scenes.size * CreditPricing.ai_image
    if current_user.credits_balance < total
      return redirect_to(project_scenes_path(@project),
        alert: "#{helpers.pluralize(scenes.size, "AI image")} need #{total} credits. You have #{current_user.credits_balance}.")
    end

    started = scenes.count { |scene| scene.start_ai_image!(current_user, scene.suggested_ai_prompt) }
    redirect_to project_scenes_path(@project),
      notice: "Generating #{helpers.pluralize(started, "AI image")}. #{started * CreditPricing.ai_image} credits charged."
  rescue User::InsufficientCredits
    redirect_to project_scenes_path(@project), alert: "Not enough credits to finish. Some images may have started."
  end

  # Every scene needs narration and an image before the project moves on.
  def approve
    if (problem = approval_problem)
      redirect_to project_scenes_path(@project, scene: problem.last), alert: problem.first
    elsif @project.storyboard?
      @project.scenes_ready! unless @project.storyboard_approved?
      redirect_to project_voice_path(@project), notice: "Storyboard approved. Next: the voice."
    else
      @project.scenes_ready!
      redirect_to project_render_path(@project), notice: "Scenes approved. Next: music and render."
    end
  end

  # "Finish my video": approves the storyboard, then FinishVideoJob makes the voice, adds suggested
  # music and renders. The storyboard page shows its progress.
  def finish
    if (problem = approval_problem)
      redirect_to project_scenes_path(@project, scene: problem.last), alert: problem.first
    elsif !@project.storyboard?
      redirect_to project_scenes_path(@project), alert: "Approve the scenes, then render from the Render step."
    elsif @project.voice_name.nil?
      redirect_to project_scenes_path(@project), alert: "Choose a voice first."
    elsif @project.scenes.any?(&:ai_generating?)
      redirect_to project_scenes_path(@project), alert: "Wait until the AI images still being made are ready."
    else
      @project.scenes_ready! unless @project.storyboard_approved?
      @project.merge_settings!({ "finish" => { "step" => "voice" } })
      FinishVideoJob.perform_later(@project)
      redirect_to project_scenes_path(@project), notice: "Finishing your video. This page updates as it goes."
    end
  end

  # The Voice pop-up's "Use this voice": the narrator Finish my video speaks with. It's picked here,
  # once the storyboard is ready, not on the new-video form, and Finish waits for it.
  def narrator
    name = params[:voice_name].to_s
    return redirect_to(project_scenes_path(@project), alert: "Choose one of the voices.") unless Ai::SpeechGenerator::VOICES.key?(name)

    @project.update!(voice_name: name)
    redirect_to project_scenes_path(@project), notice: "#{name.capitalize} will narrate your video."
  end

  # Writes a new script and storyboard for the same brief (the research is reused).
  def rewrite
    @project.start_production!(resume: true)
    redirect_to project_scenes_path(@project), notice: "Writing a new storyboard. This page updates as it goes."
  end

  # Finds pictures again for every scene.
  def create
    track = @project.voice_track

    if @project.storyboard?
      find_images
    elsif track.nil? || !track.confirmed?
      redirect_to project_voice_path(@project), alert: "Confirm the voice before creating scenes."
    elsif track.stale_for?(@project.latest_script)
      redirect_to project_voice_path(@project), alert: "The script changed since the voice was confirmed. Regenerate and confirm the voice first."
    else
      find_images
    end
  end

  private
    def refuse_while_working
      redirect_to project_scenes_path(@project), alert: @project.busy_message if @project.working?
    end

    def refuse_while_busy
      redirect_to project_scenes_path(@project), alert: @project.busy_message if @project.busy?
    end

    # Why the storyboard can't be approved yet, as [message, scene id to open], or nil.
    def approval_problem
      scenes = @project.scenes.includes(:images).to_a
      missing = scenes.reject(&:selected_image)
      unwritten = scenes.select { |scene| scene.text.blank? }

      if scenes.empty?
        [ "Create scenes before approving them.", nil ]
      elsif unwritten.any?
        [ "#{helpers.pluralize(unwritten.size, "scene")} still #{unwritten.size == 1 ? "needs" : "need"} narration.", unwritten.first.id ]
      elsif missing.any?
        [ "#{helpers.pluralize(missing.size, "scene")} still need an image.", missing.first.id ]
      end
    end

    def find_images
      if @project.settings["scenes_searching"]
        redirect_to project_scenes_path(@project), notice: "Already finding images."
      else
        mode = params[:image_mode].presence_in(Project::IMAGE_MODES) || @project.image_mode
        @project.merge_settings!({ "scenes_searching" => true, "image_mode" => mode })
        FindSceneImagesJob.perform_later(@project)
        redirect_to project_scenes_path(@project), notice: "Finding images for each scene. This page refreshes when it's done."
      end
    end

    def set_project
      @project = current_user.projects.find(params[:project_id])
      @project.recover_stopped_work!
    end
end
