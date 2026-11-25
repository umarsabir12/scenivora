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

  # The user a cost is for: set on it, or the owner of its project or creation.
  OWNER_SQL = "COALESCE(api_usages.user_id, projects.user_id, creations.user_id)".freeze

  scope :since, ->(time) { where(api_usages: { created_at: time.. }) }
  scope :for_user, ->(user) { left_joins(:project, :creation).where("#{OWNER_SQL} = ?", user.id) }

  # Total cost per user id.
  def self.sum_by_user
    left_joins(:project, :creation).group(Arel.sql(OWNER_SQL)).sum(:cost_usd)
  end

  private
    def has_owner
      errors.add(:base, "A cost needs a project, a creation or a user") unless project || creation || user
    end
end
