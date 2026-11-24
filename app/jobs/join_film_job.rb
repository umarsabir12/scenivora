require "tmpdir"

# Joins a Video studio film's chosen takes, in shot order, into one MP4. Free: local ffmpeg only.
# Each take is first brought to the film's size, frame rate and sound format, so the cuts join
# without re-encoding and a take without sound doesn't drop the others' sound.
class JoinFilmJob < ApplicationJob
  queue_as :default

  def perform(film)
    return unless film.joining?

    takes = film.shots.map(&:chosen_take)
    raise Media::Ffmpeg::Error, "Every shot needs a finished take first." if takes.empty? || takes.any?(&:nil?)

    width, height = film.frame_size
    ffmpeg = Media::Ffmpeg.new(width: width, height: height)
    Dir.mktmpdir("film-#{film.id}") do |dir|
      parts = takes.each_with_index.map do |take, index|
        take.file.open do |clip|
          ffmpeg.film_clip(clip.path, File.join(dir, format("shot-%03d.mp4", index + 1)), width: width, height: height)
        end
      end
      output = ffmpeg.concat(parts, File.join(dir, "film.mp4"))

      File.open(output, "rb") do |io|
        film.file.attach(io: io, filename: "#{film.title.parameterize.presence || "film"}-#{film.id}.mp4", content_type: "video/mp4")
      end
      film.update!(status: :ready, error: nil, duration_ms: ffmpeg.duration_ms(output))
    end
  rescue StandardError => e
    Rails.logger.error("Film #{film.id} join failed: #{e.class}: #{e.message}")
    film.update!(status: :failed, error: e.is_a?(Media::Ffmpeg::Error) ? e.message : "Couldn't join the takes. Try again.")
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ film.user, :creations ])
  end
end
