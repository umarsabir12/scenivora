module Ai
  # Raised by any AI provider service. Callers rescue this one class, whichever provider failed.
  class Error < StandardError
    MODERATION_BLOCKED = "the provider's safety check refused this prompt. Leave out real people's names " \
                         "and well-known characters or brands, then try again."
    # A provider's own bill: the app's account with it is empty or reserved. Users never see this (it's
    # the owner's to top up), only ENGINE_UNAVAILABLE; the log keeps the provider's words. Runware said
    # "Insufficient credits, ... Please add your credit card and top-up your balance" and "Insufficient
    # available balance. 3.3 credits are currently reserved..." (2026-12-04).
    PROVIDER_ACCOUNT = /insufficient (available )?(balance|credits)|insufficient_quota|top-?up your balance|add your credit card|credits are currently reserved/i
    ENGINE_UNAVAILABLE = "this engine isn't available right now. Please try again later."

    # The message a user sees for a provider's error: the same, unless it's about the app's account with
    # the provider. Keeps a "Video generation failed: " style prefix.
    def self.for_user(message)
      text = message.to_s
      return text unless text.match?(PROVIDER_ACCOUNT)

      Rails.logger.warn("Provider account needs topping up: #{text}")
      prefix = text[/\A[^:]{1,40}: /]
      "#{prefix}#{prefix ? ENGINE_UNAVAILABLE : ENGINE_UNAVAILABLE.upcase_first}"
    end

    # The provider's error as an Ai::Error, or as Ai::OutOfCredits when the provider account has no
    # credit left (OpenAI answers 429 with "insufficient_quota"). The message carries the provider's
    # own reason when it gave one, rather than only the HTTP status.
    def self.from(error, prefix)
      body = error.respond_to?(:response) && error.response.is_a?(Hash) ? error.response[:body] : nil
      details = provider_details(body)
      # Faraday ends its message with " for POST https://..."; users see these messages, so the
      # provider's address is left out.
      message = error.message.sub(/ for [A-Z]+ \S+\z/, "")
      return OutOfCredits.new("#{prefix}: #{message}") if body.to_s.include?("insufficient_quota")
      return new("#{prefix}: #{MODERATION_BLOCKED}") if details["code"] == "moderation_blocked"

      new("#{prefix}: #{details['message'].presence || message}")
    end

    def self.provider_details(body)
      parsed = body.is_a?(String) ? JSON.parse(body) : body
      parsed.is_a?(Hash) && parsed["error"].is_a?(Hash) ? parsed["error"] : {}
    rescue JSON::ParserError
      {}
    end
    private_class_method :provider_details
  end
end
