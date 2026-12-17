require "tmpdir"

# Renders the final MP4 with ffmpeg: one clip per scene (a zooming still, a cut from a video, or a teaching board drawn as it's
# narrated), burned-in captions, the narration,
# and background music ducked underneath. Also makes a thumbnail. Runs locally, so it costs no API money.
class RenderVideoJob < ApplicationJob
  queue_as :default

  FPS = 30
  MAX_IMAGE_BYTES = 30.megabytes
  # Source videos are downloaded once per render and cut locally: streaming a seek into a remote
  # WebM took 6 to 18 minutes for a 6 s clip on a slow link, while download plus cut took ~10 s.
  MAX_VIDEO_BYTES = 150.megabytes

  class RenderError < StandardError; end

  CAPTIONS_SKIPPED = "Captions were skipped: this ffmpeg can't draw text (it has no libass). " \
                     "Install it with `brew install ffmpeg-full`, then render again.".freeze

  def perform(project)
    voice = project.voice_track
    raise RenderError, "The narration is not ready." unless voice&.ready? && voice.file.attached?

    scenes = project.scenes.includes(images: { file_attachment: :blob }).to_a
    raise RenderError, "Every scene needs an image before rendering." if scenes.empty? || scenes.any? { |scene| scene.selected_image.nil? }

    music = project.music_track if project.music_track&.ready?
    ffmpeg = Media::Ffmpeg.new(**project.frame_size)

    Dir.mktmpdir("render-#{project.id}") do |dir|
      video_sources = {}
      board = Board::Clips.new(project, scenes, voice, ffmpeg) if scenes.any? { |scene| scene.selected_image.board? }
      clips = scenes.each_with_index.map do |scene, index|
        progress(project, "Preparing scene #{index + 1} of #{scenes.size}...")
        media = scene.selected_image
        clip_path = File.join(dir, format("clip-%03d.mp4", index + 1))
        if media.board?
          board.clip(index, frames_for(scene), FPS, clip_path)
        elsif media.video?
          # An AI clip (the video hook) is stored with the scene; archive footage is downloaded.
          key = media.stored_file? ? "stored-#{media.id}" : media.image_url
          source = video_sources[key] ||= begin
            path = File.join(dir, format("video-%03d", video_sources.size + 1))
            media.stored_file? ? write_blob(media.file, path) : Media::Download.to_file(media.image_url, path, max_bytes: MAX_VIDEO_BYTES)
          end
          ffmpeg.video_clip(source, media.clip_start_ms.to_i, frames_for(scene), clip_path, fps: FPS, stretch: media.ai?)
        else
          image_path = fetch_image(media, File.join(dir, format("image-%03d", index + 1)))
          ffmpeg.still_clip(image_path, frames_for(scene), clip_path, fps: FPS, zoom_in: index.even?)
        end
      end

      progress(project, "Joining scenes...")
      video_path = ffmpeg.concat(clips, File.join(dir, "video.mp4"))

      narration_path = write_blob(voice.file, File.join(dir, "narration"))
      captions_path = write_captions(project, voice, ffmpeg, narration_path, File.join(dir, "captions.ass"))

      progress(project, captions_path ? "Adding captions, narration and music..." : "Adding narration and music...")
      final_path = ffmpeg.finish(
        video_path: video_path,
        narration_path: narration_path,
        music_path: (write_blob(music.file, File.join(dir, "music")) if music),
        music_volume: music ? music.volume / 100.0 : 0.0,
        duration_ms: scenes.last.end_ms,
        captions_path: captions_path,
        shade: !flat_look?(project),
        output_path: File.join(dir, "final.mp4")
      )
      thumbnail_path = ffmpeg.thumbnail(final_path, File.join(dir, "thumbnail.jpg"))

      progress(project, "Saving the video...")
      project.video.attach(io: File.open(final_path, "rb"), filename: "#{project.title.parameterize.first(60)}.mp4", content_type: "video/mp4")
      project.thumbnail.attach(io: File.open(thumbnail_path, "rb"), filename: "#{project.title.parameterize.first(60)}-thumbnail.jpg", content_type: "image/jpeg")
    end

    project.update!(status: :rendered, render_error: nil)
  rescue StandardError => e
    Rails.logger.error("Render failed for project #{project.id}: #{e.class}: #{e.message}")
    # Keep an earlier render available if there is one.
    project.update!(status: project.video.attached? ? :rendered : :media_ready, render_error: user_facing_error(e))
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ project, :render ])
  end

  private
    # Flat drawings, the user's own style included: no photo shading, and no big title over the
    # opening, which covered the whiteboard it sat on.
    def flat_look?(project)
      [ *Ai::ImageGenerator::DRAWN_LOOKS, Ai::ImageGenerator::CUSTOM_LOOK, Project::BOARD_LOOK ].include?(project.ai_look)
    end

    # Writes the caption file, or returns nil when captions are off or ffmpeg can't draw them.
    def write_captions(project, voice, ffmpeg, narration_path, path)
      unless project.captions_enabled?
        project.merge_settings!(remove: [ "render_warning" ])
        return
      end
      unless ffmpeg.supports_captions?
        project.merge_settings!({ "render_warning" => CAPTIONS_SKIPPED })
        return
      end

      project.merge_settings!(remove: [ "render_warning" ])
      measure_pauses(voice, ffmpeg, narration_path)
      words = Captions::WordTimings.new(voice, project.latest_script).words
      Captions::AssBuilder.new(words, hook: (project.yt_title unless flat_look?(project)), **project.frame_size).write(path)
    end

    # A voice made before pauses were measured (GenerateVoiceJob) gets them now, once, so its captions
    # follow the voice too. Without them the captions are timed as before.
    def measure_pauses(voice, ffmpeg, narration_path)
      return if voice.timings.blank? || voice.timings.all? { |part| part.key?("pauses") }

      voice.update!(timings: Captions::WordTimings.add_pauses(voice.timings, ffmpeg.silences(narration_path)))
    rescue Media::Ffmpeg::Error => e
      Rails.logger.warn("Could not measure the pauses of voice track #{voice.id}: #{e.message}")
    end

    # Frame counts come from each scene's start and end, so the clips add up to the narration exactly.
    def frames_for(scene)
      [ (scene.end_ms * FPS / 1000.0).round - (scene.start_ms * FPS / 1000.0).round, 1 ].max
    end

    def fetch_image(image, path)
      if image.stored_file?
        write_blob(image.file, path)
      else
        Media::Download.to_file(image.image_url, path, max_bytes: MAX_IMAGE_BYTES)
      end
    end

    def write_blob(attachment, path)
      File.binwrite(path, attachment.download)
      path
    end

    def progress(project, message)
      Turbo::StreamsChannel.broadcast_replace_to(
        [ project, :render ], target: "render_progress", partial: "renders/progress", locals: { message: message }
      )
    end

    def user_facing_error(error)
      case error
      when RenderError, Media::Error, Media::Ffmpeg::Error, Board::Animator::Error then error.message
      else "Rendering failed. Please try again."
      end
    end
end
