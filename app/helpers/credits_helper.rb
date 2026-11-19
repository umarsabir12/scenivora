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
    "create_video_refund" => "Refund: video failed",
    "create_speech" => "Text to speech",
    "create_speech_refund" => "Refund: speech failed",
    "manual_grant" => "Credits added"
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
    rows = [ [ "AI image for a scene", "Storyboard", "#{pluralize(CreditPricing.ai_image, "credit")} per image" ] ]
    CreationModels::KINDS.each do |kind|
      CreationModels.for(kind).each { |model| rows << [ model.name, CreationsController::TITLES.fetch(kind), model.credit_label ] }
    end
    rows
  end

  def credit_reason(transaction)
    REASONS.fetch(transaction.reason) { transaction.reason.humanize }
  end
end
