require "test_helper"

# The Islamic depiction rule in code (Project#required_depiction): the AI planner's own rule can be
# missing (planning failed) or wrong, and a face that must stay hidden must never be shown.
class ProjectDepictionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  def project(prompt, instructions: nil, facts: [])
    users(:one).projects.create!(prompt: prompt, instructions: instructions, tone: "documentary", target_length_minutes: 3,
                                 settings: { "research" => { "facts" => facts } })
  end

  test "a Companion or one of the Prophet's family hides faces" do
    [ "Bilal ibn Rabah: the first muezzin", "Umar ibn al-Khattab enters Jerusalem", "The courage of Khalid ibn al-Walid",
      "Abu Bakr as-Siddiq and the cave", "Fatima al-Zahra", "Husayn ibn Ali at Karbala", "Stories of the Sahaba",
      "The Ahl al-Bayt in Medina" ].each do |prompt|
      assert_equal "no_face", project(prompt).required_depiction, prompt
    end
  end

  test "other spellings and honorifics hide faces too" do
    [ "Khalid Bin Walid: the Sword of Allah", "Hazrat Umar and the widow", "Bilal: the first muezzin",
      "Hamza ibn Abdul-Muttalib at Uhud", "Hamza ibn Abd al-Muttalib", "Omar bin Khattab's justice", "Umar Farooq",
      "Usman bin Affan's generosity", "Ali ibn Abu Talib", "Hussain ibn Ali", "Imam Hussain at Karbala",
      "Saad bin Abi Waqas in Persia", "Abu Huraira and the cat", "Muadh bin Jabal in Yemen", "Zaid bin Haritha",
      "Khalid (RA) at Yarmouk", "The story of Sayyiduna Bilal", "Abu Bakr radi allahu anhu" ].each do |prompt|
      assert_equal "no_face", project(prompt).required_depiction, prompt
    end
  end

  test "a prophet is never shown" do
    [ "The life of the Prophet Muhammad ﷺ", "The Hijra of Muhammad ﷺ to Medina", "Prophet Yusuf in Egypt",
      "The Prophet's last sermon", "The Messenger of Allah in Ta'if", "Prophet Musa and Pharaoh",
      "A Companion of the Prophet who freed slaves", "Hazrat Musa and the sea", "Muhammad (SAW) in Medina",
      "Nabi Isa", "Sayyiduna Ibrahim and the fire" ].each do |prompt|
      assert_equal "no_figure", project(prompt).required_depiction, prompt
    end
  end

  test "a prophet's story is never shown even when the topic doesn't say Prophet" do
    [ "Story of Musa and Pharaoh", "Yusuf and his brothers in Egypt", "Noah’s Ark and the flood", "Yunus and the whale",
      "The life of Ibrahim", "Stories of the Prophets" ].each do |prompt|
      assert_equal "no_figure", project(prompt).required_depiction, prompt
    end
  end

  test "the Islamic saints (awliya) hide faces; Christian saints and scholars are shown" do
    [ "Abdul Qadir Jilani, the saint of Baghdad", "Data Ganj Bakhsh of Lahore", "Rumi and Shams of Tabriz",
      "Khwaja Moinuddin Chishti in Ajmer", "Lal Shahbaz Qalandar", "Rabia Basri", "Ghous-e-Azam" ].each do |prompt|
      assert_equal "no_face", project(prompt).required_depiction, prompt
    end
    [ "Saint Francis of Assisi", "Imam Abu Hanifa", "Imam Ghazali" ].each do |prompt|
      assert_equal "normal", project(prompt).required_depiction, prompt
    end
  end

  test "ordinary people who share a name stay normal" do
    [ "Omar Sharif: Hollywood's Egyptian star", "Muhammad Ali's greatest fight", "Muhammad Ali Jinnah and the Lahore Resolution",
      "Ali Khan's cricket career", "The Hasan family restaurant", "Simo Häyhä: the White Death",
      "Hasan Ali's best spell", "Bilal Hassan's startup", "Khalid Khan at the Olympics", "Moses Malone's MVP season",
      "Mansa Musa the richest man", "Life of Ibrahim Lodi", "Harun al-Rashid in Baghdad", "Yusuf Islam (Cat Stevens)" ].each do |prompt|
      assert_equal "normal", project(prompt).required_depiction, prompt
    end
  end

  test "the instructions and research facts count too" do
    assert_equal "no_face", project("The first call to prayer", instructions: "Tell it through Bilal ibn Rabah.").required_depiction
    assert_equal "no_face", project("The first call to prayer", facts: [ "Bilal ibn Rabah gave the first adhan in Medina." ]).required_depiction
    assert_equal "no_figure", project("The first revelation", facts: [ "The Prophet Muhammad ﷺ was in the cave of Hira." ]).required_depiction
  end

  test "a scene takes the strictest of its own rule, the planner's and the one in code" do
    bilal = project("Bilal ibn Rabah: the first muezzin")
    plain = bilal.scenes.create!(position: 1, text: "x", start_ms: 0, duration_ms: 5_000, plan: { "depiction" => "normal" })
    prophet = bilal.scenes.create!(position: 2, text: "x", start_ms: 0, duration_ms: 5_000, plan: { "depiction" => "no_figure" })

    assert_equal "no_face", plain.depiction, "the planner said normal, the topic says no face"
    assert_equal "no_figure", prophet.depiction
    assert_equal "no_face", plain.ai_style
  end

  test "with no plan at all (planning failed), a Companion's video still gets no opening clip" do
    bilal = project("Bilal ibn Rabah: the first muezzin")
    bilal.scenes.create!(position: 1, text: "Bilal climbed the wall.", start_ms: 0, duration_ms: 5_000)

    assert_no_enqueued_jobs(only: GenerateHookJob) do
      assert_equal "No opening clip: the opening scene involves a revered figure.", bilal.start_ai_hook!
    end
  end
end
