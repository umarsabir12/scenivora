# The public Pricing page: how credits work and what they buy (CreditsHelper#credit_prices, the same
# list the signed-in Credits page shows). No plans or packs yet: there is no payment provider.
class PricingController < ApplicationController
  skip_before_action :authenticate_user!
  layout "landing"

  def show
  end
end
