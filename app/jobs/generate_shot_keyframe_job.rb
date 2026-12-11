# Makes the AI start picture of one film shot: the shot's description in its look and the film's shape,
# with IMAGE_PROVIDER like scene images (Runware: about $0.001), or, when the shot has a character, on
# the first engine that takes characters (FLUX 3.1, $0.015) with the character's pictures, so the same
# person appears across shots. Credits were charged when the user asked for it; they are refunded
# here if it fails.
class GenerateShotKeyframeJob < ApplicationJob
  queue_as :default

  def perform(shot, credits_charged)
    film = shot.film
    result = generator_for(shot).call(prompt: shot.prompt, style: shot.style, size: FilmShot::KEYFRAME_SIZES.fetch(film.shape),
                                      character: shot.character, real_person: GenerateCreationJob::STUDIO_REAL_PEOPLE)
    extension = Rack::Mime::MIME_TYPES.invert.fetch(result.content_type, ".png")
    shot.start_image.attach(io: StringIO.new(result.image), filename: "shot-#{shot.id}-keyframe#{extension}", content_type: result.content_type)
    film.user.api_usages.create!(provider: result.provider, operation: "film_keyframe", units: 1, cost_usd: result.cost_usd)
    shot.update!(start_source: "image", keyframe_status: nil, keyframe_error: nil)
  rescue StandardError => e
    Rails.logger.error("Keyframe failed for film shot #{shot.id}: #{e.class}: #{e.message}")
    film.user.grant_credits!(credits_charged, reason: "film_keyframe_refund")
    shot.update!(keyframe_status: "failed", keyframe_error: e.is_a?(Ai::Error) ? Ai::Error.for_user(e.message) : "The picture couldn't be made. Credits refunded.")
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ shot.film.user, :creations ])
  end

  private
    def generator_for(shot)
      return Ai::ImageGenerator.new unless shot.character

      model = CreationModels.with_references.first or raise Ai::Error, "No engine can draw characters right now."
      Ai::ImageGenerator.new(provider: model.provider, model: model.model, **{ sizes: model.sizes }.compact)
    end
end
