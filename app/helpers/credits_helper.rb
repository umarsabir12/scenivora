module CreditsHelper
  # What a ledger entry was for, in words. Unknown reasons are shown as they are stored.
  REASONS = {
    "ai_image" => "AI image",
    "ai_image_refund" => "Refund: AI image failed",
    "create_image" => "Create image",
    "create_image_refund" => "Refund: image failed",
    "create_speech" => "Text to speech",
    "create_speech_refund" => "Refund: speech failed",
    "manual_grant" => "Credits added"
  }.freeze

  def credit_reason(transaction)
    REASONS.fetch(transaction.reason) { transaction.reason.humanize }
  end
end
