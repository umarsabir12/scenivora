module CreditsHelper
  # Below this the sidebar's balance turns red ($0.50 of credits).
  LOW_BALANCE = 50

  # What a ledger entry was for, in words. Unknown reasons are shown as they are stored.
  REASONS = {
    "ai_image" => "AI image",
    "ai_image_refund" => "Refund: AI image failed",
    "create_image" => "Image studio",
    "create_image_refund" => "Refund: image failed",
    "ai_hook" => "AI video hook",
    "ai_hook_refund" => "Refund: AI video hook failed",
    "ai_thumbnail" => "AI thumbnail",
    "ai_thumbnail_refund" => "Refund: AI thumbnail failed",
    "create_video" => "Video studio",
    "film_keyframe" => "Film: start picture",
    "film_keyframe_refund" => "Refund: film start picture failed",
    "create_video_refund" => "Refund: video failed",
    "create_speech" => "Text to speech",
    "create_speech_refund" => "Refund: speech failed",
    "manual_grant" => "Credits added",
    "admin_grant" => "Credits added by Scenivora",
    "admin_removal" => "Credits removed by Scenivora",
    "dev_test_grant" => "Credits added"
  }.freeze

  # What making a video costs nothing for, during early access.
  FREE_ITEMS = [
    "Research and script writing",
    "Finding archive pictures and footage",
    "Voice-over for your videos",
    "Background music",
    "Rendering the video",
    "YouTube title, description and tags"
  ].freeze

  # What costs credits, as [action, where, price] rows, from CreditPricing and
  # config/creation_models.yml. The Credits and Pricing pages both show this list.
  def credit_prices
    low, high = hook_credit_range
    rows = [ [ "AI image for a scene", "Storyboard", "#{pluralize(CreditPricing.ai_image, "credit")} per image" ],
             [ "AI video hook", "New video or Short", "#{low}–#{high} credits per clip, by engine" ],
             [ "AI thumbnail", "New video or Short", "#{pluralize(CreditPricing.ai_image, "credit")} per thumbnail" ] ]
    CreationModels::KINDS.each do |kind|
      CreationModels.for(kind).each { |model| rows << [ model.name, CreationsController::TITLES.fetch(kind), model.credit_label ] }
    end
    rows
  end

  # The Credits page's price list, grouped by where the credits are spent. Each item is
  # [name, product or nil, note or nil, [[credits, unit], ...]], one rate per quality for video.
  def credit_price_groups
    image = CreditPricing.ai_image
    low, high = hook_credit_range
    groups = { "Videos & Shorts" => [
      [ "AI image", nil, "For any scene no real picture fits", [ [ image, "per image" ] ] ],
      [ "AI video hook", nil, "An opening clip of up to #{Project::HOOK_MAX_SECONDS} s, if you turn it on", [ [ "#{low}–#{high}", "per clip, by engine" ] ] ],
      [ "AI thumbnail", nil, "A 1280 × 720 cover in your video's look", [ [ image, "per thumbnail" ] ] ]
    ] }
    CreationModels::KINDS.each do |kind|
      groups[CreationsController::TITLES.fetch(kind)] = CreationModels.for(kind).map do |model|
        rates = if model.credits_per_second
                  model.credits_per_second.map { |quality, credits| [ credits, "per second · #{quality}" ] } +
                    model.credits_per_second_with_sound.to_h.map { |quality, credits| [ credits, "per second · #{quality} with sound" ] }
        elsif model.credits_per_1000_characters then [ [ model.credits_per_1000_characters, "per 1,000 characters" ] ]
        else [ [ model.credits_per_image, "per image" ] ]
        end
        [ model.name, model.product, model.tagline, rates ]
      end
    end
    groups
  end

  # What a balance pays for, as [count, what] rows: AI images, seconds of Balanced (or the first)
  # video engine at 720p, and characters of voice-over.
  def credit_buys(balance)
    video = CreationModels.find("video", "runware-wan-3") || CreationModels.for("video").first
    per_second = video&.credits_per_second.to_h.fetch("720p") { video&.credits_per_second.to_h.values&.min }
    speech = CreationModels.for("speech").first
    [ [ balance / CreditPricing.ai_image, "AI images" ],
      ([ balance / per_second, "seconds of #{video.name} video at 720p" ] if per_second.to_i.positive?),
      ([ balance / speech.credits_per_1000_characters * 1000, "characters of voice-over" ] if speech&.credits_per_1000_characters) ].compact
  end

  def credit_reason(transaction)
    REASONS.fetch(transaction.reason) { transaction.reason.humanize }
  end

  private

  # The cheapest and dearest AI video hook across the Video studio engines.
  def hook_credit_range
    CreationModels.for("video").map { |engine| Project.hook_format(engine).last }.minmax
  end
end
