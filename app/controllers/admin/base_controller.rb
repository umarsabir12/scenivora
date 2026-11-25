# The Admin dashboard (/admin): for users with admin set. Everyone else gets a plain 404, so the
# section doesn't show it exists.
class Admin::BaseController < ApplicationController
  before_action :require_admin

  private
    def require_admin
      render file: Rails.public_path.join("404.html"), status: :not_found, layout: false unless current_user.admin?
    end

    # The background job queue (Solid Queue's own database), or nil where there's none (tests).
    def job_counts
      return unless SolidQueue::Record.connection.data_source_exists?(SolidQueue::FailedExecution.table_name)

      { running: SolidQueue::ClaimedExecution.count, queued: SolidQueue::ReadyExecution.count,
        scheduled: SolidQueue::ScheduledExecution.count, failed: SolidQueue::FailedExecution.count }
    end
end
