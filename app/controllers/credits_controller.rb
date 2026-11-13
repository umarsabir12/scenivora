# The Credits page: the balance, what each paid action costs, and the user's credit history.
# Prices come from CreditPricing and config/creation_models.yml, so the page follows them.
# Buying credits isn't here yet: there is no payment provider.
class CreditsController < ApplicationController
  HISTORY_LIMIT = 50

  def show
    @studio_models = CreationModels::KINDS.flat_map do |kind|
      CreationModels.for(kind).map { |model| [ CreationsController::TITLES.fetch(kind), model ] }
    end
    @transactions = current_user.credit_transactions.includes(:project).order(created_at: :desc, id: :desc).limit(HISTORY_LIMIT)
  end
end
