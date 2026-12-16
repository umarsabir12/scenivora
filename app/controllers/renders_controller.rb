# The Render step: optional background music, then the MP4 built locally with ffmpeg, then publish.
class RendersController < ApplicationController
  before_action :set_project
  before_action :require_voice_confirmed

  def show
    @music = @project.music_track if @project.music_track&.ready?
    # Once the video is rendered the music card is hidden; "Change" (?music=1) brings it back for a re-render.
    @show_music = !(@project.rendered? && @project.video.attached?) || params[:music].present?
    load_music_suggestions if @show_music && !@project.rendering?
    @captions_supported = begin
      Media::Ffmpeg.new.supports_captions?
    rescue Media::Ffmpeg::Error
      false
    end
  end

  # Music is optional, but a chosen track must be ready first.
  def create
    track = @project.music_track
    if @project.rendering? || @project.finishing?
      redirect_to project_render_path(@project), notice: "The video is already rendering."
    elsif track&.failed?
      redirect_to project_render_path(@project), alert: "The music track could not be prepared. Choose another, or remove it."
    elsif track && !track.ready?
      redirect_to project_render_path(@project), alert: "Wait until the music track is ready, or remove it."
    elsif @project.narration_outdated?
      # A new narrator (or new pronunciations): "Finish my video" makes the narration in it, re-times the scenes, keeps the
      # chosen music and renders. Its progress shows on the storyboard.
      @project.merge_settings!({ "captions" => render_captions?, "finish" => { "step" => "voice" } })
      FinishVideoJob.perform_later(@project)
      redirect_to project_scenes_path(@project), notice: "Making the narration in #{@project.narrator.capitalize}, then rendering. This page updates as it goes."
    else
      @project.update!(status: :rendering, render_error: nil, settings: @project.settings.merge("captions" => render_captions?))
      RenderVideoJob.perform_later(@project)
      redirect_to project_render_path(@project), notice: "Rendering started. This page updates as it goes."
    end
  end

  private
    def render_captions?
      params.key?(:captions) ? params[:captions] == "1" : @project.captions_enabled?
    end

    def set_project
      @project = current_user.projects.find(params[:project_id])
      @project.recover_stopped_work!
    end

    def require_voice_confirmed
      redirect_to project_voice_path(@project), alert: "Confirm the voice first." unless @project.music_available?
    end

    # Free Commons tracks for the video's tone: the hand-picked ones first, then search results.
    # There is no search box; uploads cover the rest.
    def load_music_suggestions
      @music_results = Media::MusicPicks.for(@project.tone)
      query = Project::MUSIC_QUERIES.fetch(@project.tone, "ambient background")
      found = Rails.cache.fetch([ "commons_audio", query ], expires_in: 1.hour) { Media::CommonsAudioSearch.new.search(query) }
      @music_results = (@music_results + found).uniq { |result| result.audio_url.sub(/\?.*/, "") }
    rescue Media::Error => e
      Rails.logger.warn("Music search failed: #{e.message}")
      @music_search_error = "More suggestions couldn't load. Upload your own, or try again later." if @music_results.empty?
    end
end
