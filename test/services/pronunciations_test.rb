require "test_helper"

class PronunciationsTest < ActiveSupport::TestCase
  test "reads one per line and writes them back the same way" do
    map = Pronunciations.parse("Abdülmecid = Abdul-meh-jeed\n\nno equals sign\nDrogheda= Draw-heda\n = empty")

    assert_equal({ "Abdülmecid" => "Abdul-meh-jeed", "Drogheda" => "Draw-heda" }, map)
    assert_equal "Abdülmecid = Abdul-meh-jeed\nDrogheda = Draw-heda", Pronunciations.to_text(map)
  end

  test "replaces whole words only, in any case" do
    map = { "Ali" => "Ah-lee", "Mountbatten" => "Mount-batten" }

    assert_equal "Ah-lee met Alice and Lord Mount-batten; Ah-lee left.",
      Pronunciations.apply("Ali met Alice and Lord Mountbatten; ali left.", map)
  end
end
