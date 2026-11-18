class ApiUsage < ApplicationRecord
  # A cost belongs to a YouTube project, a single-tool creation, or a user (AI Enhance, made before
  # any creation exists).
  belongs_to :project, optional: true
  belongs_to :creation, optional: true
  belongs_to :user, optional: true

  validates :provider, :operation, presence: true
  validate :has_owner
  validates :units, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :cost_usd, numericality: { greater_than_or_equal_to: 0 }

  private
    def has_owner
      errors.add(:base, "A cost needs a project, a creation or a user") unless project || creation || user
    end
end
