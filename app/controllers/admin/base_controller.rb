# The Admin dashboard (/admin): its own accounts (Admin) and login, apart from the user app, with
# its own layout. Signed-in users who aren't admins are sent to the admin sign-in like anyone else.
class Admin::BaseController < ApplicationController
  skip_before_action :authenticate_user!
  before_action :authenticate_admin!
  layout "admin"

  private
    # The background job queue (Solid Queue's own database), or nil where there's none (tests).
    def job_counts
      return unless SolidQueue::Record.connection.data_source_exists?(SolidQueue::FailedExecution.table_name)

      { running: SolidQueue::ClaimedExecution.count, queued: SolidQueue::ReadyExecution.count,
        scheduled: SolidQueue::ScheduledExecution.count, failed: SolidQueue::FailedExecution.count }
    end
end
