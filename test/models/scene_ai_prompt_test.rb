require "test_helper"

class SceneAiPromptTest < ActiveSupport::TestCase
  setup do
    @project = users(:one).projects.create!(prompt: "Shackleton", tone: "documentary", target_length_minutes: 3)
  end

  def scene(plan, text: "On 5 December 1914, Endurance left South Georgia for the Weddell Sea.")
    @project.scenes.create!(position: @project.scenes.count + 1, text: text, start_ms: 0, duration_ms: 10_000, plan: plan)
  end

  test "a prompt written into the plan is used as it is" do
    assert_equal "A wooden ship in pack ice", scene({ "ai_prompt" => "A wooden ship in pack ice" }).suggested_ai_prompt
  end

  test "a description gets the narration, which carries the year and place" do
    prompt = scene({ "visual_intent" => "The Endurance departing South Georgia." }).suggested_ai_prompt

    assert prompt.start_with?("The Endurance departing South Georgia.")
    assert_includes prompt, "5 December 1914"
  end

  test "with no description the narration is the prompt" do
    assert_equal "Pack ice at dawn.", scene({}, text: "Pack ice at dawn.").suggested_ai_prompt
  end
end
