# Admin > Projects: every user's projects, newest first, with what each cost and whether it went to
# YouTube. Filtered by status.
class Admin::ProjectsController < Admin::BaseController
  LIMIT = 100

  def index
    @status = params[:status].presence_in(Project.statuses.keys)
    scope = @status ? Project.where(status: @status) : Project.all
    @projects = scope.includes(:user).order(created_at: :desc).limit(LIMIT)
    @costs = ApiUsage.where(project_id: @projects.map(&:id)).group(:project_id).sum(:cost_usd)
    @counts = Project.group(:status).count
  end
end
