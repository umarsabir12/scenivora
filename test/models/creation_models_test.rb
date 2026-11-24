require "test_helper"

class CreationModelsTest < ActiveSupport::TestCase
  test "video credits are per second at the quality, at the sound rate when an engine charges more for sound" do
    veo = CreationModels.find("video", "runware-veo-3-1-fast")
    assert_equal 6 * 30, CreationModels.credits_for(veo, "", "duration" => 6, "resolution" => "1080p", "sound" => true)
    assert_equal 6 * 20, CreationModels.credits_for(veo, "", "duration" => 6, "resolution" => "1080p", "sound" => false)
    assert_equal 6 * 20, CreationModels.credits_for(veo, "", "duration" => "6", "resolution" => "1080p", "sound" => "0")

    flux = CreationModels.find("video", "runware-flux-3-video")
    assert_equal 5 * 34, CreationModels.credits_for(flux, "", "duration" => 5, "resolution" => "720p", "sound" => true)
    assert_equal 5 * 34, CreationModels.credits_for(flux, "", "duration" => 5, "resolution" => "720p", "sound" => false), "FLUX's sound is free"
  end

  test "every video engine's credits are at least twice its list price, silent and with sound" do
    { "runware-veo-3-1-fast" => [ 0.10, 0.15 ], "runware-veo-3-1" => [ 0.20, 0.40 ],
      "runware-kling-3-pro" => [ 0.112, 0.168 ], "runware-kling-2-6-pro" => [ 0.07, 0.14 ] }.each do |key, (silent, sound)|
      model = CreationModels.find("video", key)
      model.credits_per_second.each_value { |credits| assert_operator credits, :>=, (silent * 200).round(6), key }
      model.credits_per_second_with_sound.each_value { |credits| assert_operator credits, :>=, (sound * 200).round(6), key }
    end
  end
end
