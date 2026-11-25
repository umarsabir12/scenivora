# The Admin dashboard's front page: what the AI providers cost (against the daily budget), users and
# credits, projects and uploads, studio results, the job queue, and the newest projects.
class Admin::DashboardController < Admin::BaseController
  DAILY_BUDGET_USD = 1
  DAYS = 14
  TOP_OPERATIONS = 10

  def show
    usage = ApiUsage.where(created_at: DAYS.days.ago.beginning_of_day..).pluck(:created_at, :cost_usd)
    @daily = (0...DAYS).to_h { |back| [ back.days.ago.to_date, 0 ] }
                       .merge(usage.group_by { |at, _| at.to_date }.transform_values { |rows| rows.sum(&:last) }) { |_, _, cost| cost }
                       .sort.reverse.to_h
    @spend = { today: @daily.fetch(Date.current, 0), week: @daily.first(7).sum(&:last),
               month: ApiUsage.where(created_at: 30.days.ago..).sum(:cost_usd) }
    by_operation = ApiUsage.where(created_at: 30.days.ago..).group(:operation).sum(:cost_usd).sort_by { |_, cost| -cost }
    rest = by_operation.drop(TOP_OPERATIONS)
    @by_operation = by_operation.first(TOP_OPERATIONS).map { |operation, cost| [ operation.humanize, cost ] }
    @by_operation << [ "Everything else (#{rest.size})", rest.sum(&:last) ] if rest.any?

    @users = { total: User.count, new_this_week: User.where(created_at: 7.days.ago..).count, credits: User.sum(:credits_balance) }
    @projects = Project.group(:status).count
    @shorts = Project.where("settings->>'format' = 'short'").count
    @uploads = Project.where("settings->'youtube_upload'->>'status' = 'done'").count
    @studio = Creation.ready.group(:kind).count.merge("film" => Film.ready.count)
    @jobs = job_counts

    @recent = Project.includes(:user).order(created_at: :desc).limit(8)
    @costs = ApiUsage.where(project_id: @recent.map(&:id)).group(:project_id).sum(:cost_usd)
  end
end
