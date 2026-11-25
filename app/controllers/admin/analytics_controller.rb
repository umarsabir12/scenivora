# Admin > Analytics: the last 30 days day by day (sign-ups, projects, studio results, AI spend,
# credits used), how far projects get (made, scripted, rendered, on YouTube), what a finished
# video costs, the video types people pick, spend per provider, and the users who cost the most.
class Admin::AnalyticsController < Admin::BaseController
  DAYS = 30
  TOP_USERS = 8

  def show
    since = (DAYS - 1).days.ago.beginning_of_day
    @days = (0...DAYS).map { |back| (DAYS - 1 - back).days.ago.to_date }
    @daily = {
      signups: per_day(User.where(created_at: since..).pluck(:created_at)),
      projects: per_day(Project.where(created_at: since..).pluck(:created_at)),
      studio: per_day(Creation.where(created_at: since..).pluck(:created_at)),
      spend: per_day(ApiUsage.since(since).pluck(:created_at, :cost_usd)),
      credits_used: per_day(CreditTransaction.where(created_at: since..).where(amount: ...0).where.not("reason LIKE ?", "admin_%")
                                             .pluck(:created_at, :amount).map { |at, amount| [ at, -amount ] })
    }

    @funnel = funnel
    rendered = Project.rendered.to_a
    costs = ApiUsage.where(project_id: rendered.map(&:id)).group(:project_id).sum(:cost_usd)
    @cost_per_video = rendered.partition(&:short?).zip([ "Short", "Long video" ]).to_h do |projects, name|
      [ name, projects.any? ? projects.sum { |project| costs.fetch(project.id, 0) } / projects.size : nil ]
    end
    @types = Project.all.group_by { |project| project.video_type.name }.transform_values(&:size).sort_by { |_, count| -count }
    @providers = ApiUsage.since(since).group(:provider).sum(:cost_usd).sort_by { |_, cost| -cost }
    top = ApiUsage.since(since).sum_by_user.sort_by { |_, cost| -cost }.first(TOP_USERS)
    users = User.where(id: top.map(&:first)).index_by(&:id)
    @top_users = top.filter_map { |id, cost| [ users[id], cost ] if users[id] }
  end

  private
    # Rows of [time] or [time, value] as one total per day, for every day in the window.
    def per_day(rows)
      totals = rows.group_by { |time, _| time.to_date }.transform_values { |day| day.sum { |row| row.is_a?(Array) ? row.last : 1 } }
      @days.to_h { |day| [ day, totals.fetch(day, 0) ] }
    end

    # How far all projects have got: made, past the draft (a script exists), rendered, on YouTube.
    def funnel
      statuses = Project.group(:status).count
      [ [ "Projects made", statuses.values.sum ], [ "Script written", statuses.values.sum - statuses.fetch("draft", 0) ],
        [ "Rendered", statuses.fetch("rendered", 0) ],
        [ "On YouTube", Project.where("settings->'youtube_upload'->>'status' = 'done'").count ] ]
    end
end
