# Whether a background job for a record (a project, a scene) is still waiting or running. A worker
# that dies mid-job leaves its job failed in Solid Queue, never run again, so the step it was on
# would show as running for ever (Project#recover_stopped_work!). With a queue it can't look into,
# it says yes: work is never called stopped on a guess.
module JobQueue
  def self.live_for?(record)
    gid = %("#{record.to_global_id}")
    adapter = ActiveJob::Base.queue_adapter

    if adapter.is_a?(ActiveJob::QueueAdapters::SolidQueueAdapter)
      SolidQueue::Job.where(finished_at: nil).where.missing(:failed_execution).where("arguments LIKE ?", "%#{gid}%").exists?
    elsif adapter.respond_to?(:enqueued_jobs)
      adapter.enqueued_jobs.any? { |job| Array(job[:args]).to_json.include?(gid) }
    else
      true
    end
  end
end
