require "test_helper"

class ConcurrentWorkTest < ActiveSupport::TestCase
  test "runs the items a few at a time and returns each value or error in the items' order" do
    outcomes = ConcurrentWork.map([ 3, 1, 2, 0 ], threads: 3) do |n|
      sleep(n * 0.01)
      raise ArgumentError, "zero" if n.zero?

      n * 10
    end

    assert_equal [ 30, 10, 20, nil ], outcomes.map(&:value)
    assert_instance_of ArgumentError, outcomes.last.error
  end

  test "an error of a stop_on class stops new items from starting" do
    started = Queue.new
    outcomes = ConcurrentWork.map((1..20).to_a, threads: 1, stop_on: Ai::OutOfCredits) do |n|
      started << n
      raise Ai::OutOfCredits, "no credit" if n == 2

      n
    end

    assert_equal [ 1, 2 ], Array.new(started.size) { started.pop }
    assert_equal 1, outcomes[0].value
    assert_instance_of Ai::OutOfCredits, outcomes[1].error
    assert outcomes.drop(2).all?(&:nil?)
  end
end
