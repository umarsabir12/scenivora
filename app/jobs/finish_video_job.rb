# "Finish my video": after the storyboard is approved, makes the narration in the video type's voice
# (or keeps a current one), confirms it, picks a suggested free music track, renders, and writes the
# YouTube details if there are none yet, so the user goes from the storyboard to Publish in one click. It runs the same jobs as clicking through Voice
# and Render, one after another; every step is free. Progress is kept in settings["finish"] and shown
# on the storyboard page.
class FinishVideoJob < ApplicationJob
  queue_as :default

  # A step that didn't work, in words the user can act on.
  class StepFailed < StandardError; end

  FAILED = "Finishing the video failed. Try again, or go through Voice and Render yourself.".freeze

  def perform(project)
    advance(project, "voice")
    project.time_step!("voice") { narrate(project) }
    advance(project, "music")
    note = project.time_step!("music") { add_music(project) }
    advance(project, "render")
    project.time_step!("render") { render(project) }
    # The details are a nicety: if writing them fails, Publish shows why and offers Write details.
    project.time_step!("details") { GenerateMetadataJob.perform_now(project) } if project.yt_title.blank?
    project.merge_settings!({ "finish" => { "step" => "done", "note" => note }.compact })
  rescue StandardError => e
    Rails.logger.error("Finishing the video failed for project #{project.id}: #{e.class}: #{e.message}")
    project.merge_settings!({ "finish" => { "step" => "failed", "error" => e.is_a?(StepFailed) ? e.message : FAILED } })
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ project, :scenes ])
  end

  private
    def advance(project, step)
      project.merge_settings!({ "finish" => { "step" => step } })
      Turbo::StreamsChannel.broadcast_refresh_to([ project, :scenes ])
    end

    # Keeps a ready voice made from this script; otherwise makes one in the type's voice (or the
    # one the user already picked).
    def narrate(project)
      track = project.voice_track
      # A ready voice is kept unless the script or the chosen narrator changed since it was made.
      unless track&.ready? && !track.stale_for?(project.latest_script) && track.voice_name == project.narrator
        # A new track starts at the project's speed: the column's own default is 1.0.
        track ||= project.build_voice_track(speed: project.default_voice_speed)
        track.assign_attributes(voice_name: project.narrator, speed: track.speed,
                                status: :pending, error: nil, confirmed_at: nil)
        track.save!
        GenerateVoiceJob.perform_now(track)
        raise StepFailed, "The voice couldn't be made: #{track.reload.error}" unless track.ready?
      end
      project.reload.confirm_voice!
    end

    # Keeps a ready track the user chose, and adds none when they removed the music. Otherwise uses the first hand-picked track for the video's
    # tone (Media::MusicPicks), or the first search result when there is none. Returns a note when
    # the video has no music.
    def add_music(project)
      chosen = project.music_track
      return if chosen&.ready? || (chosen.nil? && project.settings["no_music"])
      raise StepFailed, "Your music track is still being prepared. Try again in a minute." if chosen&.pending? || chosen&.processing?

      result = Media::MusicPicks.for(project.tone).first ||
               Media::CommonsAudioSearch.new.search(Project::MUSIC_QUERIES.fetch(project.tone, "ambient background")).first
      return "No suggested music was found, so the video has narration only." unless result

      track = chosen || project.build_music_track
      track.file.purge if track.persisted? && track.file.attached?
      track.update!(title: result.title, credit: result.credit, license: result.license, page_url: result.page_url,
                    source_url: result.audio_url, status: :pending, error: nil, duration_ms: nil)
      PrepareMusicTrackJob.perform_now(track)
      return if track.reload.ready?

      track.destroy!
      "The suggested music couldn't be downloaded, so the video has narration only. Add music on Render and re-render."
    rescue Media::Error => e
      Rails.logger.warn("Music search failed for project #{project.id}: #{e.message}")
      "Suggested music couldn't load, so the video has narration only. Add music on Render and re-render."
    end

    def render(project)
      project.update!(status: :rendering, render_error: nil)
      RenderVideoJob.perform_now(project)
      project.reload
      raise StepFailed, "The render failed: #{project.render_error}" if project.render_error.present? || !project.rendered?
    end
end
