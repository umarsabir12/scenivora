require "test_helper"

class TopicTextTest < ActiveSupport::TestCase
  test "real topics pass: sentences, single names, acronyms, years, odd spellings and other scripts" do
    [ "How the Panama Canal was dug", "Saladin", "NBA", "WW2", "1912", "GTA 6", "Angstrom", "Schwarzschild radius",
      "couscous", "Crème brûlée", "Krzysztof", "Mississippi", "قائد اعظم", "Bilal ibn Rabah: the first muezzin" ].each do |topic|
      assert TopicText.real?(topic), "#{topic.inspect} should pass"
    end
  end

  test "keyboard mashing is refused" do
    [ "sdfkjh", "asdkjhqwe", "asdfasdf", "jkjkjk", "aaaaaa", "lkajsdlkfj", "kajsbdkajsbd", "dfg", "zxcvbnm",
      "ghjkl dfgh", "hfhfhfhf jdjdjd", "-- !!" ].each do |topic|
      assert_not TopicText.real?(topic), "#{topic.inspect} should be refused"
    end
  end

  test "a project with a mashed topic isn't saved; one saved before the check can still be edited" do
    project = users(:one).projects.build(prompt: "asdkjhqwe", tone: "documentary", target_length_minutes: 5)

    assert_not project.valid?
    assert_equal [ "Topic #{TopicText::MESSAGE}" ], project.errors.full_messages

    project = users(:one).projects.create!(prompt: "Saladin", tone: "documentary", target_length_minutes: 5)
    project.update_column(:prompt, "sdfkjh")
    assert project.reload.update(title: "Kept")
  end
end
