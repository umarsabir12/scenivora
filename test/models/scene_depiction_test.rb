require "test_helper"

class SceneDepictionTest < ActiveSupport::TestCase
  setup do
    @project = users(:one).projects.create!(prompt: "Khalid ibn al-Walid", tone: "documentary", target_length_minutes: 3)
  end

  def scene(plan)
    @project.scenes.create!(position: @project.scenes.count + 1, text: "x", start_ms: 0, duration_ms: 10_000, plan: plan)
  end

  test "revered figures use their depiction rule for AI images" do
    assert_equal "no_face", scene("depiction" => "no_face", "ai_fallback_allowed" => false).ai_style
    assert_equal "no_figure", scene("depiction" => "no_figure").ai_style
  end

  test "other real people are painted illustrations and everything else is a photo" do
    assert_equal "illustration", scene("depiction" => "normal", "ai_fallback_allowed" => false).ai_style
    assert_equal "photo", scene({}).ai_style
  end

  test "an unknown depiction is treated as normal" do
    assert_equal "normal", scene("depiction" => "cartoon").depiction
  end

  test "the whole video's rule applies to every scene, but a scene can be stricter" do
    @project.update!(settings: { "topic_depiction" => "no_face" })

    assert_equal "no_face", scene({}).depiction
    assert_equal "no_figure", scene("depiction" => "no_figure").depiction
  end

  test "AI images use the video's look, and a scene can pick its own" do
    @project.update!(ai_look: "cinematic")

    assert_equal "cinematic", scene({}).ai_style
    assert_equal "vintage", scene({}).ai_style("vintage")
    assert_equal "cartoon", scene({}).ai_style("cartoon")
    assert_equal "cinematic", scene({}).ai_style("crayon"), "an unknown look falls back to the video's"
    assert_equal "cinematic", scene({}).ai_style("custom"), "no own style was described"

    @project.update!(custom_look: "Paper cut-out collage", ai_look: "custom")
    assert_equal "custom", scene({}).ai_style
  end

  test "a real person is never in a photo look, but keeps a painted one" do
    real = scene("ai_fallback_allowed" => false)

    assert_equal "illustration", real.ai_style("cinematic")
    assert_equal "illustration", real.ai_style("vintage")
    assert_equal "watercolor", real.ai_style("watercolor")
    assert_equal "no_face", scene("depiction" => "no_face").ai_style("watercolor"), "the depiction rule always wins"
  end

  test "an AI image prompt leaves out quoted words, and a drawn look leaves out the narration" do
    narrated = @project.scenes.create!(position: 9, start_ms: 0, duration_ms: 5_000, plan: { "visual_intent" => "A man at his desk at dawn." },
                                       text: "In 1914 he wrote, “If it is 9:00, I will start.” The cue removes the argument.")
    assert_equal "A man at his desk at dawn. Period and place, from the narration: In 1914 he wrote, The cue removes the argument.",
                 narrated.suggested_ai_prompt

    @project.update!(ai_look: "stickman")
    assert_equal "A man at his desk at dawn.", narrated.reload.suggested_ai_prompt
  end
end
