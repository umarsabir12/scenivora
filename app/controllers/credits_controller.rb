# The Credits page: the balance and what it buys, the last 30 days in totals, what each paid action
# costs (CreditsHelper#credit_price_groups), and the user's credit history. Buying credits isn't
# here yet: there is no payment provider.
class CreditsController < ApplicationController
  HISTORY_LIMIT = 50

  def show
    @transactions = current_user.credit_transactions.includes(:project).order(created_at: :desc, id: :desc).limit(HISTORY_LIMIT)
    recent = current_user.credit_transactions.where(created_at: 30.days.ago..)
    refunds = recent.where("reason LIKE ?", "%_refund")
    @totals = { used: -recent.where(amount: ...0).sum(:amount), refunded: refunds.sum(:amount),
                added: recent.where(amount: 1..).where.not(id: refunds.select(:id)).sum(:amount) }
  end
end
