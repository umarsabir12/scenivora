require "tmpdir"

# Makes one single-tool creation. Credits were charged when the user asked for it; they are
# refunded here if it fails. Speech, image and video have models so far.
class GenerateCreationJob < ApplicationJob
  queue_as :default

  # The studios may show real, named people (the user's rule since 2026-12-11, as videos may since
  # 2026-11-26), so the generators aren't told everyone is made up. People a prompt doesn't name
  # still come out as ordinary people.
  STUDIO_REAL_PEOPLE = true

  def perform(creation)
    return unless creation.pending?

    creation.update!(status: :processing, error: nil)
    refresh(creation)

    case creation.kind
    when "speech" then make_speech(creation)
    when "image" then make_image(creation)
    when "video" then make_video(creation)
    else raise Ai::Error, "#{creation.kind.capitalize} has no model yet."
    end

    creation.update!(status: :ready)
  rescue StandardError => e
    Rails.logger.error("Creation #{creation.id} failed: #{e.class}: #{e.message}")
    refund(creation)
    creation.update!(status: :failed, error: user_facing_error(e))
  ensure
    refresh(creation)
  end

  private
    # Long text is voiced in parts at sentence breaks, then joined into one MP3.
    def make_speech(creation)
      chunks = NarrationParts.new(creation.prompt, limit: Ai::SpeechGenerator::MAX_INPUT_CHARACTERS).parts
      generator = Ai::SpeechGenerator.new(model: creation.model.model)
      results = chunks.map { |chunk| generator.call(text: chunk, voice: creation.voice, speed: creation.speed) }

      creation.api_usages.create!(provider: creation.model.provider, operation: "create_speech",
                                  units: results.sum(&:characters), cost_usd: results.sum(&:cost_usd))

      Dir.mktmpdir("creation-#{creation.id}") do |dir|
        paths = results.each_with_index.map do |result, index|
          File.join(dir, format("part-%03d.mp3", index + 1)).tap { |path| File.binwrite(path, result.audio) }
        end
        joined = File.join(dir, "joined.mp3")
        output = File.join(dir, "speech.mp3")
        ffmpeg = Media::Ffmpeg.new
        ffmpeg.concat(paths, joined)
        ffmpeg.master_voice(joined, output)

        File.open(output, "rb") do |io|
          creation.file.attach(io: io, filename: "speech-#{creation.id}.mp3", content_type: "audio/mpeg")
        end
        creation.update!(duration_ms: ffmpeg.duration_ms(output))
      end
    end

    def make_image(creation)
      sizes = { sizes: creation.model.sizes } if creation.model.sizes
      result = Ai::ImageGenerator.new(provider: creation.model.provider, model: creation.model.model, **sizes.to_h)
                                 .call(prompt: creation.prompt, style: creation.style, size: creation.size, character: reference_for(creation),
                                       real_person: STUDIO_REAL_PEOPLE)
      creation.api_usages.create!(provider: result.provider, operation: "create_image", units: 1, cost_usd: result.cost_usd)
      creation.file.attach(io: StringIO.new(result.image), filename: "image-#{creation.id}.png", content_type: result.content_type)
    end

    # The person an image keeps: its character, or for a "More like this one" draft face (Characters),
    # the picked draft, as an unsaved Character.
    def reference_for(creation)
      return creation.character if creation.character

      like = creation.options["like"] && creation.user.creations.find_by(id: creation.options["like"])
      Character.new(name: creation.options["name"].presence || "This person", picture: like.file.blob) if like&.file&.attached?
    end

    # One clip, from the prompt alone or from a starting picture.
    def make_video(creation)
      start = creation.input_image
      result = Ai::VideoGenerator.new(spec: creation.model).call(
        prompt: creation.prompt, style: creation.style, shape: creation.shape, duration: creation.duration,
        resolution: creation.resolution, sound: creation.sound?, real_person: STUDIO_REAL_PEOPLE,
        image: (start.download if start.attached?), image_type: (start.content_type if start.attached?)
      )
      creation.api_usages.create!(provider: result.provider, operation: "create_video", units: creation.duration, cost_usd: result.cost_usd)
      creation.file.attach(io: StringIO.new(result.video), filename: "video-#{creation.id}.mp4", content_type: result.content_type)
      creation.update!(duration_ms: creation.duration * 1000)
    end

    def refund(creation)
      return unless creation.credits_charged.positive?

      creation.user.grant_credits!(creation.credits_charged, reason: "create_#{creation.kind}_refund")
    end

    def user_facing_error(error)
      case error
      when Ai::Error then Ai::Error.for_user(error.message)
      when Media::Ffmpeg::Error then error.message
      else "Something went wrong. Your credits were refunded."
      end
    end

    def refresh(creation)
      Turbo::StreamsChannel.broadcast_refresh_to([ creation.user, :creations ])
    end
end
