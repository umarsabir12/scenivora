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

  test "a description gets the planner's place, not the narration, which the image model drew as writing (project 66)" do
    prompt = scene({ "visual_intent" => "The Endurance departing South Georgia.", "place" => "Grytviken harbour, 1914." }).suggested_ai_prompt

    assert_equal "The Endurance departing South Georgia. No people in view. Setting: Grytviken harbour, 1914.", prompt
    assert_not_includes prompt, "Weddell Sea"
    assert_equal "The Endurance departing South Georgia. No people in view.",
                 scene({ "visual_intent" => "The Endurance departing South Georgia." }).suggested_ai_prompt
  end

  test "blood as a body's measure and living bodies aren't violence; a battlefield's blood is (project 66)" do
    [ "Close-up of a blood glucose meter on a table", "Medium shot of a person checking their blood sugar",
      "A nurse taking blood pressure", "How our bodies use sugar after a meal" ].each do |idea|
      assert scene({ "visual_intent" => idea }).suggested_ai_prompt.start_with?(idea), idea
    end
    [ "Blood on the snow at Kollaa", "Bodies lying in the snow" ].each do |idea|
      assert scene({ "visual_intent" => idea }).suggested_ai_prompt.start_with?(Scene::CALM_MOMENT), idea
    end
  end

  test "a whiteboard or a screen of data faces away, so no writing shows (project 67)" do
    assert_equal "Medium shot of a researcher presenting findings beside a whiteboard seen edge-on from the side, its surface hidden.",
                 scene({ "visual_intent" => "Medium shot of a researcher presenting findings on a whiteboard." }).suggested_ai_prompt
    assert_equal "Medium shot of a researcher analyzing a computer #{Scene::TURNED_AWAY}.",
                 scene({ "visual_intent" => "Medium shot of a researcher analyzing data on a computer screen." }).suggested_ai_prompt
  end

  test "a researcher is a person: the shot isn't told nobody is in view (project 66)" do
    assert_not_includes scene({ "visual_intent" => "Medium shot of a researcher at a whiteboard" }).suggested_ai_prompt, "No people"
  end

  test "a woman reflecting is what she does; only a clause after a comma is a vague idea" do
    assert scene({ "visual_intent" => "Close-up of a woman reflecting while looking at her meter" }).suggested_ai_prompt
      .start_with?("Close-up of a woman reflecting while looking at her meter")
    assert_not_includes scene({ "visual_intent" => "A king on his throne, reflecting his brief reign" }).suggested_ai_prompt, "reflecting"
  end

  test "a diagram in a painted or photo look shows the place instead, since its labels came out as scribbles (project 66)" do
    prompt = scene({ "visual_intent" => "Medium shot of a diagram showing insulin signaling pathways", "place" => "a research lab, 2024" })
      .suggested_ai_prompt

    assert_equal format(Scene::PLACE_SHOT, place: "a research lab, 2024"), prompt
  end

  test "a woman in the shot is the cast's one woman the narration names; a researcher or two women are nobody (project 66)" do
    @project.merge_settings!({ "cast" => [
      { "name" => "Thanh", "also_called" => [], "looks" => "a 30-year-old Vietnamese woman, fair skin" },
      { "name" => "Thanh's husband", "also_called" => [ "husband" ], "looks" => "a 32-year-old Vietnamese man, fair skin" },
      { "name" => "Lan", "also_called" => [], "looks" => "a 60-year-old Vietnamese woman" }
    ] })
    worried = scene({ "visual_intent" => "Close-up of a worried woman's face" }, text: "Thanh could not sleep.")
    couple = scene({ "visual_intent" => "Medium shot of a couple walking in a park" }, text: "Thanh walked with her husband.")
    researcher = scene({ "visual_intent" => "Medium shot of a researcher at her desk" }, text: "Researchers called her Thanh.")
    both = scene({ "visual_intent" => "Medium shot of a woman cooking" }, text: "Thanh cooked with Lan.")
    unnamed = scene({ "visual_intent" => "Medium shot of a woman cooking" }, text: "She cooked.")

    assert_equal "Close-up of a worried woman's face. The woman is Thanh (a 30-year-old Vietnamese woman, fair skin).",
                 worried.suggested_ai_prompt
    assert_equal [ "Thanh" ], worried.cast_in(worried.suggested_ai_prompt).pluck("name")
    assert_includes couple.suggested_ai_prompt, "The couple are Thanh (a 30-year-old Vietnamese woman, fair skin) and " \
                                                "Thanh's husband (a 32-year-old Vietnamese man, fair skin)."
    [ researcher, both, unnamed ].each { |shot| assert_empty shot.cast_in(shot.suggested_ai_prompt), shot.text }
  end

  test "two people in the shot are the two cast members the narration names, and Bruce Lee's Lee isn't James Yimm Lee (project 69)" do
    @project.merge_settings!({ "cast" => [
      { "name" => "Bruce Lee", "also_called" => [ "Lee", "Bruce" ], "looks" => "a 24-year-old Chinese American man" },
      { "name" => "Wong Jack-man", "also_called" => [ "Wong" ], "looks" => "a 24-year-old Chinese man" },
      { "name" => "James Yimm Lee", "also_called" => [ "Lee", "James" ], "looks" => "a 44-year-old Chinese American man" }
    ] })
    fight = scene({ "visual_intent" => "Medium shot of two martial artists sparring in a closed space" },
                  text: "Bruce Lee and Wong Jack-man met privately in Oakland's Chinatown.")
    three = scene({ "visual_intent" => "Medium shot of two men talking" }, text: "Bruce Lee, Wong and James Yimm Lee met.")
    cups = scene({ "visual_intent" => "Close-up of two cups of tea" }, text: "Bruce Lee and Wong Jack-man met.")

    prompt = fight.suggested_ai_prompt
    assert_includes prompt, "in a closed space. The two are Bruce Lee (a 24-year-old Chinese American man) and " \
                            "Wong Jack-man (a 24-year-old Chinese man)."
    assert_equal [ "Bruce Lee", "Wong Jack-man" ], fight.cast_in(prompt).pluck("name")
    assert_not_includes prompt, "Chinatown"
    assert_empty three.cast_in(three.suggested_ai_prompt), "three named people are not the two"
    assert_empty cups.cast_in(cups.suggested_ai_prompt)
    assert_equal "Bruce Lee (a 24-year-old Chinese American man) and James Yimm Lee (a 44-year-old Chinese American man) trained.",
                 fight.with_looks("Bruce Lee and James Yimm Lee trained.")
    assert_equal "Lee's (a 24-year-old Chinese American man) studio", fight.with_looks("Lee's studio")
    assert_not_includes scene({ "visual_intent" => "Medium shot of a martial artist on the ground" }, text: "He conceded.")
      .suggested_ai_prompt, "No people in view"
  end

  test "a closed book is a plain book, and a place that is a book cover isn't drawn (project 69)" do
    book = scene({ "visual_intent" => "Medium shot of a book cover with martial arts imagery", "place" => "a book cover, 1975" })
    office = scene({ "visual_intent" => "Medium shot of a newspaper with martial arts headlines", "place" => "a newspaper office, 1964" })

    assert book.suggested_ai_prompt.start_with?(*Scene::BOOK_VIEWS.map(&:upcase_first))
    assert_not_includes book.suggested_ai_prompt, "cover,"
    assert office.suggested_ai_prompt.start_with?("Wide shot of a newspaper office, 1964")
    assert_not scene({ "visual_intent" => "Close-up of a book cover", "place" => "a book cover, 1975" }).send(:place_shot)
  end

  test "violence, wounds and the dead show the calm around the moment instead (project 42)" do
    [ "A dramatic scene of a soldier being hit in the face during battle.", "A pile of corpses on a snowy battlefield." ].each do |idea|
      prompt = scene({ "visual_intent" => idea }, text: "On 6 March 1940, a round struck Häyhä at Kollaa.").suggested_ai_prompt

      assert prompt.start_with?(Scene::CALM_MOMENT)
      assert_not_includes prompt, idea
      assert_includes prompt, "6 March 1940"
    end
  end

  test "a book or notes about the war show the moment instead of pages of writing" do
    prompt = scene({ "visual_intent" => "An open book with pages showing handwritten notes about the Winter War." }).suggested_ai_prompt

    assert prompt.start_with?(Scene::TEXT_FREE_MOMENT)
    assert scene({ "visual_intent" => "Close-up of the parliamentary record cover of the Act." }).suggested_ai_prompt
      .start_with?(Scene::TEXT_FREE_MOMENT), "a cover has a title on it (project 48)"
    assert_not scene({ "visual_intent" => "Snow-covered pine forest at dawn." }).suggested_ai_prompt.start_with?(Scene::TEXT_FREE_MOMENT)
  end

  test "a real person's picture is their moment, not an invented portrait" do
    prompt = scene({ "visual_intent" => "Simo Häyhä in uniform.", "ai_fallback_allowed" => false }).suggested_ai_prompt

    assert prompt.start_with?("Simo Häyhä in uniform. #{Scene::NOT_A_PORTRAIT}")
    portrait = scene({ "visual_intent" => "A portrait of Simo Häyhä in uniform.", "ai_fallback_allowed" => false }).suggested_ai_prompt
    assert portrait.start_with?("Simo Häyhä in uniform. #{Scene::NOT_A_PORTRAIT}")
    assert_not_includes scene({ "visual_intent" => "Pack ice." }).suggested_ai_prompt, Scene::NOT_A_PORTRAIT
    assert_no_match(/behind|small in the frame/, Scene::NOT_A_PORTRAIT, "real people may show their faces")
  end

  test "the project's look notes close every AI prompt, and never reach the narration" do
    @project.update!(look_notes: "Cold and wintry, pale light.", instructions: "Focus on Kollaa.")
    prompt = scene({ "visual_intent" => "Finnish soldiers in the snow." }).suggested_ai_prompt

    assert prompt.end_with?("Look: Cold and wintry, pale light.")
    assert_equal "Focus on Kollaa.", @project.instructions
  end

  test "a drawn look shows what it can't draw with people and things, never the narration: scans, X-rays, infographics (project 46)" do
    @project.update!(settings: @project.settings.merge("ai_look" => "stickman", "image_mode" => "ai_all"))
    narration = "The danger sign is an MRI showing canal narrowing."
    [ "A labeled cervical X-ray highlighting areas of wear.", "An MRI scan showing canal narrowing in the cervical spine.",
      "An infographic explaining cervical spondylosis.", "A visual summary of a graded movement plan." ].each do |idea|
      prompt = scene({ "visual_intent" => idea }, text: narration).suggested_ai_prompt

      assert prompt.start_with?(Scene::DRAWN_MOMENT), idea
      assert_not_includes prompt, narration, "FLUX 3 Klein wrote the narration out on the picture (project 52)"
    end

    @project.update!(settings: @project.settings.merge("ai_look" => "photo", "image_mode" => "real_first"))
    assert scene({ "visual_intent" => "An MRI scan of the neck." }, text: narration).suggested_ai_prompt.start_with?("An MRI scan of the neck.")
  end

  test "paystubs, statements, app screens and charts are writing: a drawing shows money things instead (projects 51, 52)" do
    @project.update!(settings: @project.settings.merge("ai_look" => "whiteboard", "image_mode" => "ai_all"))
    narration = "That paystub shows more income, but spending rises right beside it."
    [ "Close-up of a paystub with an arrow pointing to the increased income amount",
      "Close-up of a smartphone showing a bank account balance on a banking app",
      "Close-up of a monthly bill statement showing housing expenses",
      "Close-up of a laptop screen displaying a budgeting spreadsheet",
      "Close-up of a bar chart showing housing, transport, and dining expenses" ].each do |idea|
      prompt = scene({ "visual_intent" => idea }, text: narration).suggested_ai_prompt

      assert prompt.start_with?(Scene::DRAWN_MOMENT), idea
      assert_no_match(/paystub|statement|screen|spreadsheet|chart|showing|displaying|shopping bags|doctor/i,
                      prompt.delete_prefix(Scene::DRAWN_MOMENT).sub(Scene::TURNED_AWAY, ""), idea)
      assert_not_includes prompt, narration
    end
    # Project 52's planner shots, each now one drawable thing.
    assert_match(/\AClose-up of a worker's hand holding (?:#{Scene::DRAWN_MONEY.map { Regexp.escape(_1) }.join("|")})\z/,
                 scene({ "visual_intent" => "Close-up of a worker's hand holding a paystub with a highlighted raise amount" }, text: narration)
                   .suggested_ai_prompt.delete_prefix("#{Scene::DRAWN_MOMENT} "))
    assert_equal "Close-up of stacks of coins of different heights",
                 scene({ "visual_intent" => "Close-up of a graph showing the relationship between consumption and disposable income" })
                   .suggested_ai_prompt.delete_prefix("#{Scene::DRAWN_MOMENT} ")
    assert scene({ "visual_intent" => "Close-up of a hand holding shiny new car keys" }, text: narration)
      .suggested_ai_prompt.start_with?("Close-up of a hand holding shiny new car keys")
  end

  test "a drawing gets something it can draw for paper, screens and books, keeping who does what (projects 52-55)" do
    @project.update!(settings: @project.settings.merge("ai_look" => "comic", "image_mode" => "ai_all"))
    money = Regexp.union(Scene::DRAWN_MONEY)
    book = Regexp.union(Scene::BOOK_VIEWS)
    {
      "Close-up of a vintage book cover of 'The Theory of the Leisure Class' by Thorstein Veblen." => /\AClose-up of #{book}\.?\z/,
      "Close-up of a young professional smiling while reading a raise notification email" =>
        /\AClose-up of a young professional smiling while looking at a smartphone with its screen turned away\z/,
      "Close-up of a real estate listing on a smartphone with images of a larger house" => /\AClose-up of a smartphone with its screen turned away\z/,
      "Medium shot of a calculator displaying monthly mortgage payments" => /\AMedium shot of a calculator with a blank display\z/,
      "Close-up of a person signing mortgage loan documents at a table" => /\AClose-up of a person holding #{money} at a table\z/,
      "Medium shot of a person looking overwhelmed while sorting through a stack of bills" =>
        /\AMedium shot of a person looking overwhelmed while holding #{money}\z/,
      "Close-up of various bills (property tax, insurance, maintenance) laid out on a table" => /\AClose-up of #{money} laid out on a table\z/,
      "Close-up of a newspaper headline announcing Blockbuster's bankruptcy." => /\AClose-up of #{money}\.\z/,
      "Close-up of a computer screen displaying a monthly budget spreadsheet" => /\AClose-up of #{money}\z/
    }.each do |idea, expected|
      prompt = scene({ "visual_intent" => idea }).suggested_ai_prompt
      assert_match expected, prompt.delete_prefix("#{Scene::DRAWN_MOMENT} "), idea
      assert_no_match(/Veblen|Leisure Class|notification|email|listing|mortgage|bills|newspaper|headline|spreadsheet/i,
                      prompt.delete_prefix(Scene::DRAWN_MOMENT), idea)
    end
  end

  test "a chart's kind goes with it when a drawing's writing is swapped out" do
    @project.update!(settings: @project.settings.merge("ai_look" => "whiteboard", "image_mode" => "ai_all"))

    assert_equal "A simple drawing of rising costs.", scene({}).send(:without_writing, "A bar chart of rising costs.")
  end

  test "the shot leads; a story set in the past adds only its short era tag, not the narration (project 47)" do
    @project.update!(settings: @project.settings.merge("period_look" => "England, 1936. Anyone in view wears dark suits. Nothing modern."))
    prompt = scene({ "visual_intent" => "Show a vintage radio setup, symbolizing Edward's broadcast." },
                   text: "In his radio broadcast, Edward said “the woman I love.”").suggested_ai_prompt

    assert_equal "A vintage radio setup. England, 1936. No people in view. Nothing modern.", prompt
  end

  test "a shot of an object or a place keeps people out; a shot of people keeps the era's clothes (project 48)" do
    @project.update!(settings: @project.settings.merge(
      "period_look" => "United Kingdom, 1936. Anyone in view wears tailored suits and cloche hats. Nothing modern."))

    microphone = scene({ "visual_intent" => "Close-up of a vintage BBC microphone on a desk." }).suggested_ai_prompt
    assert_equal "Close-up of a vintage BBC microphone on a desk. United Kingdom, 1936. No people in view. Nothing modern.", microphone

    king = scene({ "visual_intent" => "Medium shot of a man speaking into a microphone." }).suggested_ai_prompt
    assert_includes king, "Anyone in view wears tailored suits and cloche hats."
    assert_not_includes king, "No people in view"
  end

  test "a shot the planner marks as today gets no era tag, even with no 'modern' in it (projects 58 and 59)" do
    @project.update!(settings: @project.settings.merge("period_look" => "Brooklyn, 1945. Anyone in view wears fedoras. Nothing modern."))
    historians = scene({ "visual_intent" => "Wide shot of a historian reading in a library", "present_day" => true },
                       text: "Historians call that meeting the step that opened the game.")

    assert_nil historians.period_for(historians.suggested_ai_prompt)
    assert_not_includes historians.suggested_ai_prompt, "fedoras"
    assert historians.suggested_ai_prompt.start_with?("Wide shot of a historian reading in a library")
  end

  test "a shot of today in a story set in the past gets no era tag, and its check isn't told the era (project 50)" do
    period = "United States, 1965. Anyone in view wears 1960s business attire. Nothing modern."
    @project.update!(settings: @project.settings.merge("period_look" => period))
    today = scene({ "visual_intent" => "Wide shot of a modern Berkshire Hathaway office building." },
                  text: "That shift turned Berkshire Hathaway into the core of Buffett's fortune.")
    then_ = scene({ "visual_intent" => "Medium shot of a textile mill showing idle machinery." })

    assert_not_includes today.suggested_ai_prompt, "1965"
    assert_not_includes today.suggested_ai_prompt, "That shift"
    assert_nil today.period_for(today.suggested_ai_prompt)
    assert_includes then_.suggested_ai_prompt, "United States, 1965."
    assert_equal period, then_.period_for(then_.suggested_ai_prompt), "the era tag's own \"Nothing modern\" doesn't count"
  end

  test "a logo or brand name is writing: the shot shows the moment instead (project 50)" do
    prompt = scene({ "visual_intent" => "Medium shot of the Berkshire Hathaway logo." },
                   text: "But none was stranger than the company whose name made him famous.").suggested_ai_prompt

    assert_not_includes prompt, "logo"
    assert prompt.start_with?(Scene::TEXT_FREE_MOMENT)
  end

  test "a story set today has no era tag, and the place follows the shot" do
    prompt = scene({ "visual_intent" => "Close-up of hands stretching on a yoga mat.", "place" => "a living room, 2024" },
                   text: "Start with two slow breaths.").suggested_ai_prompt

    assert_equal "Close-up of hands stretching on a yoga mat. Setting: a living room, 2024.", prompt
  end

  test "ideas an image model can't draw are taken out of the shot" do
    {
      "Show Edward VIII in a royal setting, symbolizing his brief reign." => "Edward VIII in a royal setting.",
      "Show a symbolic representation of Wallis Simpson's past marriages." => "Wallis Simpson's past marriages.",
      "Show a historical context of Edward's political views." => "A historical context of Edward's political views.",
      "Display the coronation ceremony of Edward VIII." => "The coronation ceremony of Edward VIII."
    }.each do |idea, shot|
      assert scene({ "visual_intent" => idea }, text: "x").suggested_ai_prompt.start_with?(shot), idea
    end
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
    assert scene({ "visual_intent" => "A telegram from the front" }).suggested_ai_prompt.start_with?(Scene::DRAWN_MOMENT)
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

  test "each cast member's looks go right after the name the shot calls them by; the check gets them under that name (project 58)" do
    @project.merge_settings!({ "cast" => [
      { "name" => "Nichelle Nichols", "also_called" => [ "Nichols", "Uhura" ], "looks" => "a Black American woman in her mid-30s." },
      { "name" => "Martin Luther King Jr.", "also_called" => [ "King" ], "looks" => "a Black American man of 38, thin moustache" }
    ] })
    shot = scene({ "visual_intent" => "Medium shot of Martin Luther King Jr. walking toward Uhura in a hall" }, text: "They met in 1967.")
    prompt = shot.suggested_ai_prompt

    assert prompt.start_with?("Medium shot of Martin Luther King Jr. (a Black American man of 38, thin moustache) walking " \
                              "toward Uhura (a Black American woman in her mid-30s) in a hall"), prompt
    assert_equal prompt, shot.with_looks(prompt), "added once"
    assert_equal "Uhura (Nichelle Nichols): a Black American woman in her mid-30s. Martin Luther King Jr.: a Black American " \
                 "man of 38, thin moustache.", shot.people_notes(prompt)
    assert shot.shows_real_person?(prompt)
  end

  test "a team's uniform is drawn plain; an army's or a film's keeps its name (project 59)" do
    team = scene({ "visual_intent" => "Medium shot of Jackie Robinson in a Kansas City Monarchs uniform, bat on his shoulder" })
    army = scene({ "visual_intent" => "Medium shot of a soldier in a Red Army uniform" })
    film = scene({ "visual_intent" => "Uhura in a Starfleet uniform at her console", "fiction" => true })

    assert_includes team.suggested_ai_prompt, "Jackie Robinson in #{Scene::PLAIN_UNIFORM}, bat on his shoulder"
    assert_includes army.suggested_ai_prompt, "a Red Army uniform"
    assert_includes film.suggested_ai_prompt, "a Starfleet uniform"
  end

  test "a shot of named people gets the era but not its clothes list; a crowd keeps it (project 59)" do
    @project.update!(settings: @project.settings.merge(
      "period_look" => "Brooklyn, 1945. Anyone in view wears double-breasted suits and fedoras. Nothing modern.",
      "cast" => [ { "name" => "Jackie Robinson", "also_called" => [ "Robinson" ], "looks" => "a 26-year-old man" } ]
    ))
    batting = scene({ "visual_intent" => "Medium shot of Jackie Robinson swinging a bat" }).suggested_ai_prompt
    crowd = scene({ "visual_intent" => "Wide shot of fans cheering Robinson at Ebbets Field" }).suggested_ai_prompt

    assert_equal "Medium shot of Jackie Robinson (a 26-year-old man) swinging a bat Brooklyn, 1945. Nothing modern.", batting
    assert_includes crowd, "Anyone in view wears double-breasted suits and fedoras."
  end

  test "after a possessive the looks follow the 's" do
    @project.merge_settings!({ "cast" => [ { "name" => "Jackie Robinson", "also_called" => [ "Robinson" ], "looks" => "a 26-year-old man" } ] })
    prompt = scene({ "visual_intent" => "Close-up of Jackie Robinson’s hands gripping a bat" }, text: "In 1947 he played.").suggested_ai_prompt

    assert_includes prompt, "Jackie Robinson’s (a 26-year-old man) hands gripping a bat"
  end

  test "a name inside another word isn't a cast member, and a scene that hides faces gets no looks" do
    @project.merge_settings!({ "cast" => [ { "name" => "Martin Luther King Jr.", "also_called" => [ "King" ], "looks" => "a man" } ] })

    assert_empty scene({}).cast_in("A Viking longship at dawn")
    assert_empty scene({ "depiction" => "no_face" }).cast_in("King at the podium")
  end

  test "sums being written and letter patterns become things a picture can show" do
    scene = Scene.new(plan: {})
    assert_equal "Close-up of a hand arranging coins on a table",
                 scene.send(:concrete, "Close-up of a hand arranging the patterns HHT and THH on a table").sub("coins in two rows", "coins")
    assert_equal "Close-up of a hand arranging coins",
                 scene.send(:concrete, "Close-up of a hand writing down the probability calculation on paper")
  end
end
