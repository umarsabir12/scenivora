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
    SIZES = { "1536x1024" => :landscape, "1024x1536" => :portrait, "1024x1024" => :square, "1536x864" => :thumbnail }.freeze
    SIZE = "1536x1024".freeze # landscape, closest to 16:9
    # Image studio's YouTube thumbnail: 16:9, made to be read small, and the one shape that may carry
    # words: a short title the user puts in quotes (THUMBNAIL_RULES).
    THUMBNAIL_SIZE = "1536x864".freeze
    THUMBNAIL_RULES = "A YouTube thumbnail: one bold, clear focal subject large in the frame, strong contrast and " \
                      "saturated colour, uncluttered, still readable when shown small on a phone. If the description " \
                      "puts words in quotes, show exactly those words once as a big, bold, clean title in at most five " \
                      "words; otherwise no text. No logos, watermarks or signatures.".freeze
    # The sentences of the style rules that forbid all writing, dropped for a thumbnail.
    NO_WRITING = /(?:No words, letters or numbers[^.]*\.|No text, captions[^.]*\.)/

    # The looks a user can pick, for Image studio and for a video's AI images. Keys are stored on
    # creations and projects, so don't rename one. "illustration" is the oil painting.
    LOOKS = { "photo" => "Documentary photo", "cinematic" => "Cinematic film still", "vintage" => "Vintage archive photo",
              "illustration" => "Oil painting", "watercolor" => "Ink & watercolour",
              "stickman" => "Stickman", "whiteboard" => "Whiteboard sketch", "cartoon" => "2D cartoon",
              "anime" => "Anime style", "comic" => "Comic book", "animated_3d" => "3D animated", "clay" => "Clay animation",
              "pixel" => "Pixel art" }.freeze
    # Looks that could pass as a photograph. A real person is never shown in one (Scene#ai_style).
    PHOTO_LOOKS = %w[photo cinematic vintage].freeze
    # Drawn and animated looks: a video in one of these gets an AI image for every scene, since real
    # archive photos would clash with it (Project#image_mode).
    DRAWN_LOOKS = %w[stickman whiteboard cartoon anime comic animated_3d clay pixel].freeze
    # A project's own style, described in words (Project#custom_look); not offered in the studios.
    CUSTOM_LOOK = "custom".freeze
    # Drawn looks keep to one simple style, so a video's pictures look like one set, and draw no
    # writing: in project 33 notes, calendars, diagrams and speech bubbles all came out with gibberish
    # words. Said at the start too (WORDLESS_LEAD), where the image model pays most attention.
    # The objects aren't named any more: told "any note, sign, calendar, checklist or speech bubble is blank
    # or shows simple icons", FLUX 3 Klein put blank flags, bubbles, calendars and checklists in the
    # corners of most whiteboard pictures (projects 53, 54).
    SAME_STYLE = "Keep the same simple style throughout. No words, letters or numbers anywhere.".freeze
    WORDLESS_LEAD = "Wordless".freeze
    # Said again before the subject for the drawn looks: the image model weighs the start of a prompt
    # most, and with the style only at the end it drew "stick figures" with clothed, filled-in bodies.
    STYLE_LEADS = {
      "stickman" => "Stick-figure drawing, every person drawn with thin single black lines:",
      "whiteboard" => "Hand-drawn black marker sketch on plain white paper:",
      "cartoon" => "Flat 2D cartoon illustration:",
      "anime" => "Japanese anime-style illustration, cel-shaded, characters with large expressive eyes:",
      "comic" => "Comic-book panel:",
      "animated_3d" => "3D animated film still:",
      "clay" => "Stop-motion clay animation still:",
      "pixel" => "Low-resolution pixel art, a retro video game scene made of big visible square pixels:"
    }.freeze

    # Added to every prompt. Signatures are banned because FLUX copies painters' marks.
    NO_MARKS = "No text, captions, logos, watermarks or signatures. No graphic violence or injuries.".freeze
    # Said only when the picture has a flag or banner in it: named in every prompt, they were drawn into
    # pictures that had none.
    FLAG_RULE = "Flags and banners are plain, with no writing or symbols.".freeze
    FLAG_WORDS = /\b(?:flags?|banners?|standards?|pennants?)\b/i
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
      "stickman" => "A stick-figure drawing. Every person is a stick figure: a plain circle for the head with dot " \
                    "eyes, and single thin black lines for the body, arms and legs, with no clothes and no filled " \
                    "bodies. Animals and things are simple black line doodles. A plain off-white background with a " \
                    "few flat colour accents; clean, minimal and hand-drawn, like an explainer video. " \
                    "#{SAME_STYLE} #{NO_MARKS}",
      # "On a clean white board" drew the board itself: half of project 51's pictures were photos of a
      # whiteboard on a wall, with its frame, tray and the room around it, and small doodles lost in it.
      "whiteboard" => "A whiteboard-explainer sketch: black and dark-blue marker line drawings with light colour " \
                      "fills, large and filling most of the picture, on a plain white background that is the whole " \
                      "picture. Never a photo of a whiteboard: no board frame, marker tray, wall, room or edges. " \
                      "#{SAME_STYLE} #{NO_MARKS}",
      "cartoon" => "A flat 2D cartoon illustration: bold clean outlines, bright flat colours, simple shapes and " \
                   "expressive characters, like a modern animated explainer. #{SAME_STYLE} #{NO_MARKS}",
      "anime" => "A hand-drawn anime-style illustration: clean line art, cel shading, expressive characters and " \
                 "painted backgrounds with soft light. #{SAME_STYLE} #{NO_MARKS}",
      "comic" => "A comic-book panel: bold ink outlines, halftone dots, dramatic angles and strong flat colours. No " \
                 "speech bubbles, captions or sound-effect words. #{SAME_STYLE} #{NO_MARKS}",
      "animated_3d" => "A 3D animated film still: soft, rounded stylised characters, warm cinematic lighting and " \
                       "smooth materials, like a family animated feature. #{SAME_STYLE} #{NO_MARKS}",
      "clay" => "A stop-motion clay animation still: handmade plasticine characters and sets, visible fingerprints " \
                "and soft studio light. #{SAME_STYLE} #{NO_MARKS}",
      "pixel" => "Pixel art in a retro 16-bit game style: a limited colour palette and crisp square pixels. " \
                 "#{SAME_STYLE} #{NO_MARKS}",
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

    # Added to a photo or illustration prompt that mentions people, when the scene is not about a real,
    # named person (no_face and no_figure carry their own rules). Only then: FLUX reads any talk of
    # people as an order to add some, and filled an "empty boxing gym" with boxers. People show their
    # faces, so shots look natural; a scene about a real person may show them too (the channel's rule
    # since 2026-11-26). Only Islamic topics hide faces: the no_face and no_figure depictions.
    ANONYMOUS_RULE = "Everyone in the picture is an ordinary, made-up person who looks like no real or famous " \
                     "individual.".freeze
    PEOPLE_WORDS = /\b(people|persons?|man|men|woman|women|boys?|girls?|child(ren)?|kids?|crowds?|audience|
                       spectators?|fans?|soldiers?|troops|army|armies|warriors?|riders?|horsemen|cavalry|infantry|
                       knights?|legion(s|aries)?|sailors?|guards?|figures?|
                       silhouettes?|boxers?|fighters?|players?|athletes?|workers?|family|families|couple|
                       he|she|his|her|him|they|them|their|hands?|faces?|crew|companions?|party|
                       historians?|journalists?|reporters?|scientists?|doctors?|nurses?|patients?|actors?|actress(?:es)?|
                       officers?|lieutenants?|captains?|candidates?|recruits?|students?|teachers?|leaders?|speakers?|
                       guests?|delegates?|politicians?|ministers?|priests?|monks?|merchants?|farmers?|villagers?|
                       passengers?|astronauts?|engineers?|volunteers?|staff|employees?|officials?|researchers?|colleagues?|
                       professionals?|clinicians?|participants?|interviewers?|experts?|individuals?|
                       martial\s+artists?|opponents?|rivals?|witnesses?|instructors?|challengers?|competitors?|wrestlers?|
                       dancers?|sparring\s+partners?)\b/ix
    FACE_RULE_STYLES = [ *LOOKS.keys, CUSTOM_LOOK ].freeze
    MAX_CUSTOM_STYLE = 200

    # Said first when an Image studio character's pictures are sent along (Character): tested 2026-12-04
    # on FLUX 3.1, the same face, glasses, cap and jacket came out in a new scene. The character's name
    # stays out: a character named "goku footballer" got every image refused by FLUX's moderation, a
    # well-known character's name, while the same prompts worked with another character.
    # No "in a new scene": with the cinematic look it turned a character's plain-background angle drafts
    # into camps with flags and people (2026-12-04); the user's prompt sets the scene.
    CHARACTER_LEAD = "The main person is the one in the reference %<pictures>s: keep the same face, hair, build " \
                     "and clothes.".freeze

    # Said first when a video's cast pictures are sent along (CastPictures). Face and hair only, each
    # dressed for the scene: told "face, hair and build", FLUX 3.1 still copied the picture's T-shirt.
    CAST_LEAD = "The person named has the face in the reference picture: keep the same face and hair, dressed " \
                "for this scene.".freeze
    CAST_LEAD_MANY = "The people named have the faces in the reference pictures, in the order they are named: keep " \
                     "the same faces and hair, each dressed differently for this scene.".freeze

    # Realistic looks go to REALISTIC_IMAGE_PROVIDER, the rest to IMAGE_PROVIDER. FLUX klein dressed 1940
    # Finns in today's parkas and modern camouflage in three runs of prompt changes (0 of 6 usable,
    # project 43); OpenAI's gpt-image-1-mini drew period wool coats and fur hats on the same prompts. But
    # OpenAI shut gpt-image-1-mini down on 2026-12-01, the day it was switched on here, so realistic looks
    # are back on the configured provider until its replacement (gpt-image-2.6) is priced and tested.
    REALISTIC_PROVIDER = DEFAULT_PROVIDER

    # A generator for a scene's look: see REALISTIC_PROVIDER.
    def self.for_style(style)
      default = ENV.fetch("IMAGE_PROVIDER", DEFAULT_PROVIDER)
      provider = PHOTO_LOOKS.include?(style) ? ENV.fetch("REALISTIC_IMAGE_PROVIDER", default) : default
      new(provider: provider)
    end

    # provider: a PROVIDERS name. model: that provider's model, or nil for its default.
    # options: passed to the provider, such as a fake client (tests).
    def initialize(provider: ENV.fetch("IMAGE_PROVIDER", DEFAULT_PROVIDER), model: nil, **options)
      provider_class = PROVIDERS.fetch(provider.to_s) { raise ArgumentError, "Unknown image provider: #{provider}" }
      @provider = provider_class.new(model: model, **options)
    end

    # real_person: the image stands in for a real, named person (a storyboard scene the planner
    # marked so), so it isn't told the people are made up. custom_style: the words for the "custom" look; the
    # safety rules are still added after them. character: an Image studio Character whose pictures (front
    # and angles) are sent along, for providers that take reference pictures.
    # references: a video's cast pictures (CastPictures), for the people the prompt names.
    def call(prompt:, style: "photo", size: SIZE, real_person: false, custom_style: nil, character: nil, references: [])
      rules =
        if style == CUSTOM_LOOK && custom_style.present?
          "In this style: #{custom_style.to_s.squish.first(MAX_CUSTOM_STYLE)}. #{SAME_STYLE} #{NO_MARKS}"
        else
          STYLE_RULES.fetch(style) { raise ArgumentError, "Unknown image style: #{style}" }
        end
      rules = "#{ANONYMOUS_RULE} #{rules}" if FACE_RULE_STYLES.include?(style) && prompt.match?(PEOPLE_WORDS) && !real_person && !character
      rules = "#{rules} #{FLAG_RULE}" if prompt.match?(FLAG_WORDS)
      shape = SIZES.fetch(size) { raise ArgumentError, "Unknown image size: #{size}" }
      thumbnail = shape == :thumbnail
      rules = "#{rules.gsub(NO_WRITING, "").squish} #{THUMBNAIL_RULES}" if thumbnail

      lead = STYLE_LEADS[style] || ("Illustration in the style described below:" if style == CUSTOM_LOOK)
      lead = "#{WORDLESS_LEAD} #{lead[0].downcase}#{lead[1..]}" if lead && !thumbnail
      pictures = character&.reference_uris || Array(references)
      lead = [ format(CHARACTER_LEAD, pictures: pictures.many? ? "pictures" : "picture"), lead ].compact.join(" ") if character
      lead = [ (pictures.many? ? CAST_LEAD_MANY : CAST_LEAD), lead ].compact.join(" ") if !character && pictures.any?
      subject = [ lead, prompt.strip ].compact.join(" ")
      sent = { references: pictures } if pictures.any?
      image, content_type, cost_usd = @provider.generate(prompt: "#{subject}\n\n#{rules}", shape: shape, **sent.to_h)
      Result.new(image: image, content_type: content_type, provider: @provider.class::NAME, model: @provider.model,
                 cost_usd: cost_usd)
    end
  end
end
