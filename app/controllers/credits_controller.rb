# The Credits page: the balance, what each paid action costs (CreditsHelper#credit_prices), and the
# user's credit history. Buying credits isn't here yet: there is no payment provider.
class CreditsController < ApplicationController
  HISTORY_LIMIT = 50

  def show
    @transactions = current_user.credit_transactions.includes(:project).order(created_at: :desc, id: :desc).limit(HISTORY_LIMIT)
  end
end
