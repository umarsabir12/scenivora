require "tmpdir"

class GenerateVoiceJob < ApplicationJob
  queue_as :default

  def perform(track)
    project = track.project
    script = project.latest_script
    raise Ai::Error, "There is no script to narrate yet." unless script

    track.update!(status: :processing, error: nil, script_digest: AudioTrack.digest_for(script, project.pronunciations))
    broadcast(track)

    narration = narrate(script.body, track, project)

    track.update!(status: :ready, duration_ms: narration.duration_ms, timings: narration.timings)
    # A storyboard's voice counts once the user confirms it; older projects moved on here.
    status = project.storyboard? ? project.status : :voice_ready
    project.merge_settings!({ "ai_voice" => true }, status: status)
    record_usage(project, narration)
    refresh(track)
  rescue StandardError => e
    Rails.logger.error("Voice generation failed for track #{track.id}: #{e.class}: #{e.message}")
    track.update!(status: :failed, error: user_facing_error(e))
    refresh(track)
  end

  private
    # Narration (one part per paragraph, pauses, one MP3), attached to the track. Its pauses are
    # measured too, for captions of parts whose words didn't pair up with the voice's.
    def narrate(text, track, project)
      Dir.mktmpdir("voice-track-#{track.id}") do |dir|
        progress = ->(index, count) { broadcast(track, progress: "Generating part #{index + 1} of #{count}...") }
        narration = Narration.new(text, voice: track.voice_name, speed: track.speed.to_f, pronounce: project.pronunciations, progress: progress).build(dir)
        File.open(narration.path, "rb") do |io|
          track.file.attach(io: io, filename: "narration-project-#{track.project_id}.mp3", content_type: "audio/mpeg")
        end
        narration.with(timings: with_pauses(narration.timings, Media::Ffmpeg.new, narration.path))
      end
    end

    # Each part's measured pauses, so captions follow the voice (Captions::WordTimings) where the
    # voice's own word timings are missing.
    def with_pauses(timings, ffmpeg, path)
      Captions::WordTimings.add_pauses(timings, ffmpeg.silences(path))
    rescue Media::Ffmpeg::Error => e
      Rails.logger.warn("Could not measure the narration's pauses: #{e.message}")
      timings
    end

    def record_usage(project, narration)
      project.api_usages.create!(
        provider: Ai::SpeechGenerator::PROVIDER,
        operation: "voice",
        units: narration.characters,
        cost_usd: narration.cost_usd
      )
    end

    def user_facing_error(error)
      case error
      when Ai::Error, Media::Ffmpeg::Error then error.message
      else "Voice generation failed. Please try again."
      end
    end

    # Once the run finishes, reload the Voice tab so the Confirm button reflects the new state.
    def refresh(track)
      Turbo::StreamsChannel.broadcast_refresh_to([ track.project, :voice ])
    end

    def broadcast(track, progress: nil)
      Turbo::StreamsChannel.broadcast_replace_to(
        [ track.project, :voice ],
        target: "voice_panel",
        partial: "voices/panel",
        locals: { project: track.project, track: track, progress: progress }
      )
    end
end
