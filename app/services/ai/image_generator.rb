module Ai
  # The only way into image generation. It adds the style and safety rules to every prompt and hands
  # the call to a provider (app/services/ai/image_providers/), chosen by name: a Studio model names its
  # own in config/creation_models.yml; scene images use IMAGE_PROVIDER (default openai). Callers depend
  # on Result and Ai::Error only, so adding a provider means adding one class to PROVIDERS.
  class ImageGenerator
    Error = Ai::Error

    Result = Data.define(:image, :content_type, :provider, :model, :cost_usd)

    PROVIDERS = [ ImageProviders::Openai, ImageProviders::Runware ].index_by { |provider| provider::NAME }.freeze
    DEFAULT_PROVIDER = ImageProviders::Openai::NAME

    # The sizes callers ask for (OpenAI's names, kept since creations store them), by shape. Each
    # provider makes its own nearest size for the shape.
    SIZES = { "1536x1024" => :landscape, "1024x1536" => :portrait, "1024x1024" => :square }.freeze
    SIZE = "1536x1024".freeze # landscape, closest to 16:9

    # The looks a user can pick, for Image studio and for a video's AI images. Keys are stored on
    # creations and projects, so don't rename one. "illustration" is the oil painting.
    LOOKS = { "photo" => "Documentary photo", "cinematic" => "Cinematic film still", "vintage" => "Vintage archive photo",
              "illustration" => "Oil painting", "watercolor" => "Ink & watercolour" }.freeze
    # Looks that could pass as a photograph. A real person is never shown in one (Scene#ai_style).
    PHOTO_LOOKS = %w[photo cinematic vintage].freeze

    # Added to every prompt. Signatures are banned because FLUX copies painters' marks.
    NO_MARKS = "No text, captions, signs, logos, watermarks or signatures; flags and banners are plain, " \
               "with no writing or symbols. No graphic violence or injuries.".freeze
    STYLE_RULES = {
      "photo" => "Photorealistic documentary still. No text, captions, signs, logos, watermarks, signatures, " \
                 "flags or religious symbols. No graphic violence or injuries.",
      "cinematic" => "Cinematic film still: colour-graded, dramatic natural light, shallow depth of field, " \
                     "widescreen composition, true to the era and place described. #{NO_MARKS}",
      "vintage" => "An authentic-looking vintage archive photograph from the era described: black-and-white or " \
                   "faded sepia, film grain, soft focus and slight vignetting. #{NO_MARKS}",
      "illustration" => "A hand-painted historical illustration in an oil-painting style, with visible brush " \
                        "strokes: clearly a painting, never a photograph. No text, captions, signs, logos, " \
                        "watermarks or painter's signature. No graphic violence or injuries.",
      "watercolor" => "An ink-and-watercolour illustration with loose ink linework and soft washes of colour: " \
                      "clearly a drawing, never a photograph. #{NO_MARKS}",
      # Revered religious figures, such as the Prophet's companions: never a face.
      "no_face" => "A cinematic painted historical scene, true to the era and region described. People appear " \
                   "only from behind, in silhouette against the light, or far in the distance, never in profile: " \
                   "no face is ever visible. No text, letters, calligraphy, banners with writing, logos, watermarks " \
                   "or painter's signature. No graphic violence, blood or injuries.",
      # Prophets: not shown in any form, not even as a silhouette.
      "no_figure" => "A cinematic painted historical scene with no people in it at all: no figures, silhouettes " \
                     "or crowds. Show the place, the landscape, architecture, objects or light, true to the era and " \
                     "region described. No text, letters, calligraphy, logos, watermarks or painter's signature."
    }.freeze

    # Added to a photo or illustration prompt that mentions people (no_face and no_figure carry their
    # own). Only then: FLUX reads any talk of people as an order to add some, and filled an "empty
    # boxing gym" with boxers. Made-up people may show their faces, so shots look natural; a scene
    # about a real, named person keeps every face turned away, so no image can pass as them.
    # Said as what to show first: FLUX follows "faces away from the camera" better than "no faces".
    FACE_RULE = "Everyone in the picture faces away from the camera: we see their backs, or small figures far " \
                "away, never in profile. Do not show a recognizable face of any person.".freeze
    ANONYMOUS_RULE = "Everyone in the picture is an ordinary, made-up person who looks like no real or famous " \
                     "individual.".freeze
    PEOPLE_WORDS = /\b(people|persons?|man|men|woman|women|boys?|girls?|child(ren)?|kids?|crowds?|audience|
                       spectators?|fans?|soldiers?|troops|army|armies|warriors?|riders?|horsemen|cavalry|infantry|
                       knights?|legion(s|aries)?|sailors?|guards?|figures?|
                       silhouettes?|boxers?|fighters?|players?|athletes?|workers?|family|families|couple|
                       he|she|his|her|him|they|them|their|hands?|faces?|crew|companions?|party)\b/ix
    FACE_RULE_STYLES = LOOKS.keys.freeze

    # provider: a PROVIDERS name. model: that provider's model, or nil for its default.
    # options: passed to the provider, such as a fake client (tests).
    def initialize(provider: ENV.fetch("IMAGE_PROVIDER", DEFAULT_PROVIDER), model: nil, **options)
      provider_class = PROVIDERS.fetch(provider.to_s) { raise ArgumentError, "Unknown image provider: #{provider}" }
      @provider = provider_class.new(model: model, **options)
    end

    # real_person: the image stands in for a real, named person (a storyboard scene the planner
    # marked so), whose face is never shown.
    def call(prompt:, style: "photo", size: SIZE, real_person: false)
      rules = STYLE_RULES.fetch(style) { raise ArgumentError, "Unknown image style: #{style}" }
      if FACE_RULE_STYLES.include?(style) && prompt.match?(PEOPLE_WORDS)
        rules = "#{real_person ? FACE_RULE : ANONYMOUS_RULE} #{rules}"
      end
      shape = SIZES.fetch(size) { raise ArgumentError, "Unknown image size: #{size}" }

      image, content_type, cost_usd = @provider.generate(prompt: "#{prompt.strip}\n\n#{rules}", shape: shape)
      Result.new(image: image, content_type: content_type, provider: @provider.class::NAME, model: @provider.model,
                 cost_usd: cost_usd)
    end
  end
end
