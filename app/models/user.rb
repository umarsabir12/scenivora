class User < ApplicationRecord
  devise :database_authenticatable, :registerable, :recoverable, :rememberable, :validatable

  class InsufficientCredits < StandardError; end

  has_many :projects, dependent: :destroy
  has_many :credit_transactions, dependent: :destroy
  has_many :creations, dependent: :destroy
  has_many :films, dependent: :destroy
  has_many :api_usages, dependent: :destroy
  has_many :youtube_channels, dependent: :destroy

  normalizes :email, with: ->(email) { email.strip.downcase }

  # admin: true for whoever runs the app; they also get the Admin dashboard (/admin).
  scope :admins, -> { where(admin: true) }

  validates :credits_balance, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  # Takes credits for a paid action. Locks the user row so two requests can't spend the same credits.
  def charge_credits!(amount, reason:, project: nil)
    with_lock do
      raise InsufficientCredits, "Needs #{amount} credits, has #{credits_balance}" if credits_balance < amount

      change_credits!(-amount, reason: reason, project: project)
    end
  end

  # An admin's change from the Admin dashboard: adds credits, or takes them away (never below zero).
  def adjust_credits_by_admin!(amount)
    with_lock do
      amount = -credits_balance if amount.negative? && -amount > credits_balance
      change_credits!(amount, reason: amount.negative? ? "admin_removal" : "admin_grant", project: nil) unless amount.zero?
    end
    amount
  end

  # Adds credits: a grant, or a refund after a failed paid action.
  def grant_credits!(amount, reason:, project: nil)
    with_lock { change_credits!(amount, reason: reason, project: project) }
  end

  private
    def change_credits!(amount, reason:, project:)
      update!(credits_balance: credits_balance + amount)
      credit_transactions.create!(amount: amount, balance_after: credits_balance, reason: reason, project: project)
    end
end
