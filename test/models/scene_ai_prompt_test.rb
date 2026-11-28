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

  test "a picture idea that is itself writing shows the moment instead, in any look" do
    narration = "Farmers petitioned the Minister. On 12 October 1932, a newspaper was already calling it an “emu war.”"
    prompt = scene({ "visual_intent" => "a contemporary newspaper headline referencing the 'emu war'" }, text: narration).suggested_ai_prompt

    assert prompt.start_with?(Scene::TEXT_FREE_MOMENT)
    assert_includes prompt, "12 October 1932"
    assert_not_includes prompt, "headline"
    assert_not_includes prompt, "emu war", "quoted words stay out"

    @project.update!(settings: @project.settings.merge("ai_look" => "stickman", "image_mode" => "ai_all"))
    assert scene({ "visual_intent" => "A telegram from the front" }).suggested_ai_prompt.start_with?(Scene::TEXT_FREE_MOMENT)
  end

  test "graphics, timelines, montages and comparisons show the moment instead (project 37's garbled pictures)" do
    [ "A timeline graphic showing Hitler's rise to power in 1933.", "A visual representation of the skepticism, perhaps with a question mark graphic.",
      "A montage of Tandey's military achievements and decorations post-war.", "A visual comparison between the legend of Tandey and his actual military record.",
      "Images of the Matania painting alongside historical accounts of Hitler." ].each do |intent|
      assert scene({ "visual_intent" => intent }).suggested_ai_prompt.start_with?(Scene::TEXT_FREE_MOMENT), intent
    end
    photo = "A historical photograph of Henry Tandey in his military uniform."
    assert scene({ "visual_intent" => photo }).suggested_ai_prompt.start_with?(photo)
  end

  test "ordinary picture ideas that only mention signs or letters keep their description" do
    [ "Farmers sign a land lease at a table, seen from behind", "Signs of drought across the wheat fields",
      "Emus scatter as the soldiers approach" ].each do |intent|
      assert scene({ "visual_intent" => intent }).suggested_ai_prompt.start_with?(intent), intent
    end
  end
end
