# Runs slow network work (Wikipedia fetches, AI picture checks) a few items at a time instead of one
# by one, inside Rails' executor so each thread may autoload and use the database safely. Returns one
# Outcome per item, in the items' order, with the block's value or the error it raised. An error of
# a stop_on class (e.g. the provider is out of credit) stops new items from starting; those items get
# no Outcome (nil).
module ConcurrentWork
  Outcome = Data.define(:value, :error)

  def self.map(items, threads: 4, stop_on: nil)
    queue = Queue.new
    items.each_with_index { |item, index| queue << [ item, index ] }
    queue.close
    outcomes = Array.new(items.size)
    workers = Array.new([ threads, items.size ].min) do
      Thread.new do
        Rails.application.executor.wrap do
          while (item, index = queue.pop)
            outcomes[index] = begin
              Outcome.new(value: yield(item), error: nil)
            rescue StandardError => e
              queue.clear if stop_on && e.is_a?(stop_on)
              Outcome.new(value: nil, error: e)
            end
          end
        end
      end
    end
    ActiveSupport::Dependencies.interlock.permit_concurrent_loads { workers.each(&:join) }
    outcomes
  end
end
