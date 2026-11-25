# Admin > Jobs: the background job queue, and the jobs that failed with their error, to run again.
class Admin::JobsController < Admin::BaseController
  LIMIT = 50

  def index
    @jobs = job_counts
    @failed = @jobs ? SolidQueue::FailedExecution.includes(:job).order(created_at: :desc).limit(LIMIT) : []
  end

  def retry
    SolidQueue::FailedExecution.find(params[:id]).retry
    redirect_to admin_jobs_path, notice: "Queued again."
  end
end
