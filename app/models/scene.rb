class Scene < ApplicationRecord
  belongs_to :project
  has_many :images, -> { order(:id) }, class_name: "SceneImage", dependent: :destroy

  validates :position, numericality: { only_integer: true, greater_than: 0 }, uniqueness: { scope: :project_id }

  before_destroy :refund_ai_image
  # A storyboard scene may wait for its narration (a scene the user just added); approval asks for it.
  validates :text, presence: true, unless: -> { project&.storyboard? }
  validates :start_ms, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :duration_ms, numericality: { only_integer: true, greater_than: 0 }

  STOPWORDS = %w[the and for with that this from into over under about after before were was are is
                 its their they them your you our his her she him not but also just than then when where
                 which while what who whom have has had been being will would could should can may might
                 one two more most some such each every many much very even only still here there
                 he she it we they i in on at of to a an as by be do did if so no].freeze

  def end_ms
    start_ms + duration_ms
  end

  # How this scene's people may be shown: "normal", "no_face" (revered figures such as the Prophet's
  # companions) or "no_figure" (prophets: not shown in any form). The strictest of this scene's own
  # rule, the whole video's rule from the planner (project settings "topic_depiction") and the one
  # decided in code (Project#required_depiction), which holds when the planner is wrong or failed.
  def depiction
    rules = Ai::ScenePlanner::DEPICTIONS
    own = plan["depiction"].presence_in(rules) || "normal"
    topic = project.settings["topic_depiction"].presence_in(rules) || "normal"
    [ own, topic, project.required_depiction ].max_by { |rule| rules.index(rule) }
  end

  # The style of this scene's AI image: the look asked for (this scene's own pick, else the video's,
  # else a documentary photo). Revered figures follow their depiction rule (Islamic topics: no face,
  # or no figure at all); everyone else, real people included, is shown in the video's own look.
  def ai_style(look = nil)
    return depiction unless depiction == "normal"

    look.presence_in(project.look_options.keys.without(Project::BOARD_LOOK)) || project.image_look
  end

  # The planner marks a close-up of a real person by allowing no AI fallback (a real picture of them
  # is better). Their AI image may show their face; only Islamic topics hide faces (depiction).
  def real_person?
    plan.fetch("ai_fallback_allowed", true) == false
  end

  def ai_generating?
    ai_status == "generating"
  end

  def ai_suggested?
    media_check == "ai_suggested"
  end

  # The prompt an AI image starts from, short and led by the scene's own shot: the planner's visual
  # intent (one camera shot), then the story's era tag (Project#period_look) for a story set in the
  # past, or the narration for one set today, then the look notes. A long shared description buried the
  # shot: project 47's "a vintage radio setup" came after about 90 words of castle gardens, autumn
  # light and people in suits, and all 16 pictures became a crowd on a lawn. Quoted text is always left
  # out, so it isn't written on anything. A drawn look gets no era and no narration: its explainers
  # need none, and the narration's words ended up drawn as gibberish (project 33). Used for the AI
  # images, the opening clip and the thumbnail.
  def suggested_ai_prompt
    [ with_looks(scene_ai_prompt), ("Look: #{project.look_notes}" if project.look_notes) ].compact_blank.join(" ")
  end

  # The real people of the video's cast (Project#cast) a prompt names, by name or another name.
  def cast_in(prompt)
    named = cast_mentions(prompt).map(&:first)
    project.cast.select { |person| named.include?(person) }
  end

  # Each cast member's first mention in the prompt: [person, start, length], in the prompt's order.
  # Longer names are matched first and a matched name isn't read again, so the "Lee" of "Bruce Lee"
  # isn't also James Yimm Lee, whose short name is "Lee" too (project 69: his face went into Bruce's
  # fight). Two people sharing a short name used alone ("Lee said") give it to the first of the cast.
  def cast_mentions(prompt)
    return [] unless depiction == "normal"

    text = prompt.to_s.dup
    names = project.cast.flat_map { |person| [ person["name"], *Array(person["also_called"]) ].compact_blank.map { |name| [ name, person ] } }
    names.sort_by.with_index { |(name, _), index| [ -name.length, index ] }.each_with_object({}) do |(name, person), first|
      text.gsub!(/(?<![[:alnum:]])#{Regexp.escape(name)}(?![[:alnum:]])/i) do |match|
        start = Regexp.last_match.begin(0)
        first[person] = [ start, match.length ] if !first[person] || start < first[person][0]
        "\0" * match.length
      end
    end.map { |person, (start, length)| [ person, start, length ] }.sort_by { |_, start, _| start }
  end

  # The shot with each cast member's looks in brackets after the name it first calls them by:
  # "Medium shot of Uhura (a Black American woman in her mid-30s...) at her station". Added at the end
  # as "Nichelle Nichols: ...", the looks came after the era tag, where FLUX klein pays least heed, and
  # under a name the shot didn't use (project 58's "Uhura"). After a possessive they follow the "'s"
  # ("Jackie Robinson's (a 26-year-old...) hands", not "Jackie Robinson (...)'s hands"). A shot already
  # carrying them is left as is.
  def with_looks(prompt)
    cast_mentions(prompt).reverse.reduce(prompt.to_s) do |text, (person, start, length)|
      looks = person["looks"].to_s.squish.chomp(".")
      next text if text.include?("(#{looks})")

      finish = start + length
      finish += text[finish, 2].length if text[finish..].to_s.match?(/\A['’]s(?![[:alnum:]])/)
      "#{text[0...finish]} (#{looks})#{text[finish..]}"
    end
  end

  # How the real people a prompt names look, for the picture check, under the name the prompt uses:
  # "Uhura (Nichelle Nichols): a Black American woman in her mid-30s...". Empty when it names none.
  def people_notes(prompt)
    cast_in(prompt).map do |person|
      used = prompt.to_s[name_pattern(person)]
      label = used.casecmp?(person["name"]) ? person["name"] : "#{used} (#{person["name"]})"
      "#{label}: #{person["looks"].to_s.squish.chomp(".")}."
    end.join(" ")
  end

  # Whether the picture stands in for a real, named person: the planner marked it so, or it names one
  # of the cast. The image model is then not told everyone in it is made up.
  def shows_real_person?(prompt)
    real_person? || cast_in(prompt).any?
  end

  # A scene inside a film, TV show, play or game (the planner's "fiction"): the story's era doesn't
  # dress it. Project 58's Uhura sat on the Enterprise bridge in a 1960s shift dress and hat.
  def fiction?
    plan["fiction"] == true
  end

  # A shot the planner marked as set today (present_day), in a story set in the past: historians now.
  def present_day?
    plan["present_day"] == true
  end

  # A shot of today in a story set in the past: project 50 (1965) asked for "a modern Berkshire Hathaway
  # office building", the era tag added "Nothing modern", and the check flagged the picture it got.
  PRESENT_DAY = /\b(?:modern(?:-day)?|today(?:['’]s)?|present[-\s]day|nowadays|20\d\d)\b/i

  # The story's era tag (Project#period_look) for a shot, or nil for a shot of today. shot: the prompt,
  # with or without the tag already added (the tag's own "Nothing modern" doesn't count).
  def period_for(shot)
    period = project.period_look or return
    return if fiction? || present_day?

    era = period.split(/(?<=\.)\s+/).first
    own = shot.to_s.include?(era) ? shot.to_s[0...shot.to_s.index(era)] : shot.to_s
    period unless own.match?(PRESENT_DAY)
  end

  def scene_ai_prompt
    return plan["ai_prompt"] if plan["ai_prompt"].present?

    intent = concrete(plan["visual_intent"])
    return with_context(place_shot || without_quotes(text)) if intent.blank?
    return with_context("#{CALM_MOMENT} #{without_quotes(text)}") if intent.match?(VIOLENT_SUBJECT)
    return "#{DRAWN_MOMENT} #{drawable(intent)}" if drawn_look? && intent.match?(DRAWN_CANNOT_SHOW)
    if intent.match?(TEXT_SUBJECT)
      return with_context(book_view(intent)) if book_shot?(intent)

      return with_context(place_shot || "#{TEXT_FREE_MOMENT} #{without_quotes(text)}")
    end
    return without_writing(intent) if drawn_look?
    # A drawn look turns a diagram into a simple drawing (without_writing); a painted or photo look drew
    # it as labels in scribbles (project 66's insulin pathway), so it shows the place instead.
    return with_context(place_shot || "#{TEXT_FREE_MOMENT} #{without_quotes(text)}") if intent.match?(/\bdiagrams?\b/i)

    intent = plain_uniforms(intent) unless fiction?
    intent = without_board_writing(intent)
    intent = "#{intent.gsub(PORTRAIT_OF, "").strip.upcase_first} #{NOT_A_PORTRAIT}" if real_person?
    with_context(with_cast_named(intent), narration: true)
  end

  # The shot names the cast member it shows when the planner wrote "a woman" and the narration names
  # one woman of the cast: "Close-up of a worried woman... The woman is Thanh." Then with_looks adds how
  # she looks and the image job sends her reference picture (GenerateSceneImageJob). Project 66's
  # Thanh was found only through the narration pasted after the shot, which the image model drew as
  # scribbles. Only a plain woman, man, girl, boy or couple counts: "a researcher" in a scene whose
  # narration names Thanh is someone else. "Two" people of any kind ("two martial artists sparring")
  # are the two the narration names, when it names exactly two: project 69's fight between Bruce Lee
  # and Wong Jack-man was drawn with a stranger.
  CAST_NOUNS = { "woman" => /\b(?:woman|lady)\b/i, "man" => /\b(?:man|gentleman)\b/i, "girl" => /\bgirl\b/i,
                 "boy" => /\bboy\b/i }.freeze
  SHOT_PERSON = /\b(?:an?|the)\s+(?:[a-z-]+\s+){0,2}?(woman|man|girl|boy|couple)\b/i
  SHOT_PAIR = /\btwo\s+((?:[a-z-]+\s+){0,2}[a-z-]+)/i

  def with_cast_named(intent)
    return intent if cast_in(intent).any?

    if intent[SHOT_PAIR, 1]&.match?(Ai::ImageGenerator::PEOPLE_WORDS)
      named = cast_in(text)
      return named.size == 2 ? "#{sentence(intent)} The two are #{named.map { |person| person["name"] }.to_sentence}." : intent
    end

    noun = intent[SHOT_PERSON, 1]&.downcase or return intent
    named = cast_in(text)
    people = (noun == "couple" ? %w[woman man] : [ noun ]).map do |wanted|
      matches = named.select { |person| person["looks"].to_s.match?(CAST_NOUNS.fetch(wanted)) }
      matches.one? ? matches.first : (return intent)
    end
    "#{sentence(intent)} The #{noun} #{noun == "couple" ? "are" : "is"} #{people.map { |person| person["name"] }.to_sentence}."
  end

  # The shot ending in a full stop, so a sentence can follow it.
  def sentence(shot)
    shot.to_s.strip.match?(/[.!?]\z/) ? shot.to_s.strip : "#{shot.to_s.strip}."
  end

  # A team's uniform by name ("a Kansas City Monarchs uniform") is drawn with the name on the chest, in
  # gibberish (project 59's test: "MONOHCIE"). It becomes a plain one; an army's or a country's stays,
  # since the check looks at its side (the period look), and so does a film's (fiction).
  TEAM_UNIFORM = /\b(?:an?\s+|the\s+)?((?:[A-Z][[:alnum:].'’&-]*\s+){1,4})(?:uniforms?|jerseys?|kits?)\b/
  NOT_A_TEAM = /\b(?:Army|Navy|Air|Marines?|Corps|Guard|Police|Wehrmacht|SS|Red|Royal|Confederate|Union|Soviet|German|British|
                 American|French|Japanese|Ottoman|Imperial|Italian|Russian|Finnish|Prussian|Austrian)\b/x
  PLAIN_UNIFORM = "a plain sports uniform with no lettering, logos or numbers".freeze

  # A whiteboard or a screen of data faces away from the camera, so its writing can't show. FLUX klein
  # filled project 67's "researcher presenting findings on a whiteboard" with scribbles, and the
  # picture check let it through.
  BOARD = /\b(?:on|at|to|in\s+front\s+of)\s+(?:an?|the|a\s+large)\s+(?:white|black|chalk)\s?boards?\b/i
  DATA_SCREEN = /\b(?:(?:data|results|figures|numbers|charts?|graphs?)\s+on\s+(?:an?|the|their|his|her)\s+(?:computer\s+)?
                 (?:screens?|monitors?)|(?:an?|the|their|his|her)\s+(?:computer\s+)?(?:screens?|monitors?)\s+(?:with|of)\s+data)\b/ix

  def without_board_writing(intent)
    intent.gsub(BOARD, "beside a whiteboard seen edge-on from the side, its surface hidden")
          .gsub(DATA_SCREEN, "a computer #{TURNED_AWAY}")
  end

  def plain_uniforms(intent)
    intent.gsub(TEAM_UNIFORM) { |uniform| Regexp.last_match(1).match?(NOT_A_TEAM) ? uniform : PLAIN_UNIFORM }
  end

  # Charges the user and queues an AI image. Returns false when one is already being generated.
  # Raises User::InsufficientCredits when the balance is too low, Project::OverBudget at the cost cap. The credits are kept on the scene
  # (ai_credits) until the image is made: whoever moves it off "generating" gives them back once, the
  # job when the image fails, or deleting the scene (refund_ai_image).
  def start_ai_image!(user, prompt, look: nil, engine: "auto")
    cost = CreditPricing.ai_image
    started = Scene.transaction do
      lock!
      next false if ai_generating?

      project.reserve_budget!(:ai_image, "This AI image")
      user.charge_credits!(cost, reason: "ai_image", project: project)
      update!(ai_status: "generating", ai_error: nil, ai_credits: cost)
      true
    end
    GenerateSceneImageJob.perform_later(self, prompt, cost, look, engine) if started
    started
  end

  # Marks an AI image that will never come (its job stopped) failed and gives its credits back, only
  # if the scene is still "generating" (see start_ai_image!).
  def stop_ai_image!(error)
    Scene.transaction do
      lock!
      next unless ai_generating?

      project.user.grant_credits!(ai_credits, reason: "ai_image_refund", project: project) if ai_credits.positive?
      update!(ai_status: "failed", ai_error: error, ai_credits: 0)
    end
  end

  def selected_image
    images.find(&:selected?)
  end

  # Search words: capitalised names first, then the longest other words. Crude, until the planner exists.
  def self.query_for(text)
    words = text.scan(/[A-Za-z][A-Za-z'-]+/).reject { |w| STOPWORDS.include?(w.downcase) }
    proper = words.select { |w| w.match?(/\A[A-Z]/) }
    others = (words - proper).sort_by { |w| -w.length }
    (proper + others).uniq(&:downcase).first(4).join(" ")
  end

  private
    # A scene deleted while its AI image is being made gives its credits back here, under a row lock;
    # the image job then finds the scene gone and refunds nothing (GenerateSceneImageJob).
    def refund_ai_image
      lock!
      return unless ai_generating? && ai_credits.positive?

      project.user.grant_credits!(ai_credits, reason: "ai_image_refund", project: project)
    end

    # A drawn or animated look, or the user's own style, for this scene's AI image.
    def drawn_look?
      [ *Ai::ImageGenerator::DRAWN_LOOKS, Ai::ImageGenerator::CUSTOM_LOOK ].include?(ai_style)
    end

    # A picture idea whose subject is itself writing, or an edited graphic rather than a moment. An AI
    # image of it comes out as scribbled pseudo-words, in any look: the Emu War Short's "a contemporary
    # newspaper headline referencing the 'emu war'" became a fake front page, and project 37's "a
    # timeline graphic", "a question mark graphic", "a montage of his decorations" and "a visual
    # comparison between the legend and his record" became title cards and paragraphs of garbled text.
    # Such a scene shows its moment instead.
    TEXT_SUBJECT = /\b(?:newspapers?|headlines?|front\s+pages?|telegrams?|petitions?|letters?\s+(?:to|from)|
                    documents?|manuscripts?|posters?|leaflets?|pamphlets?|placards?|banners?\s+reading|book\s+pages?|
                    road\s+signs?|shop\s+signs?|signposts?|graphics?|timelines?|montages?|infographics?|
                    question\s+marks?|comparisons?|side[-\s]by[-\s]side|split[-\s]screen|title\s+cards?|
                    captions?|visual\s+(?:representation|metaphor)|alongside\s+(?:historical\s+)?accounts|
                    logos?|emblems?|wordmarks?|trademarks?|brand\s+names?|branding|signage|nameplates?|
                    pay\s?stubs?|payslips?|(?:bank|bill|credit\s+card|account)\s+statements?|statements?\s+showing|receipts?|
                    invoices?|spreadsheets?|account\s+balances?|(?:screens?|apps?|dashboards?|monitors?)\s+(?:showing|displaying)|
                    (?:bar|pie|line)\s+(?:charts?|graphs?)|(?:charts?|graphs?)\s+showing|
                    (?:service|military|war)\s+records?|citations?|certificates?|maps?|books?|notebooks?|
                    diar(?:y|ies)|memoirs?|journals?|notes|pages?|covers?|records?\s+of|acts?\s+of\s+parliament)\b/ix
    TEXT_FREE_MOMENT = "The people and place of this moment, with no newspapers, letters, signs or any writing in view:".freeze

    # What a drawn look can't show: writing and graphics (TEXT_SUBJECT), scans and X-rays. Project 46's
    # stickman explainer asked for "a labeled cervical X-ray", "an MRI scan" and "an infographic", and got
    # stick figures standing in an empty frame. A drawing shows the idea with people and things instead,
    # from the shot with those words taken out. Never from the narration: FLUX 3 Klein wrote it out on
    # the picture word for word (project 52, 13 of 28 scenes). And no examples to copy: given "carrying
    # shopping bags, a doctor talking with a patient", it drew the same woman with shopping bags and a
    # man in a white coat in 8 scenes.
    MEDICAL_IMAGE = /\b(?:x-?rays?|mri|ct\s+scans?|scans?|ultrasounds?|radiographs?|imaging)\b/i
    DRAWN_CANNOT_SHOW = Regexp.union(TEXT_SUBJECT, MEDICAL_IMAGE, /\b(?:visual\s+summary|concept|illustrating|showing\s+how)\b/i,
                                     /\b(?:bills?|polic(?:y|ies)|tax\s+forms?|graphs?|charts?|icons?|emails?|notifications?|websites?|
                                         web\s?pages?|homepages?|listings?|statements?|reports?|materials?|headlines?|promotional\s+art|
                                         posters?|(?:laptops?|computers?|smartphones?|phones?|tablets?|calculators?)\s+
                                         (?:showing|displaying|screens?)|on\s+(?:an?|the|their)\s+(?:laptop|computer|smartphone|phone|tablet))\b/ix)
    DRAWN_MOMENT = "One simple drawing that shows this with people, objects and actions, with no writing, numbers, " \
                   "labels, paper, screens, charts or diagrams anywhere:".freeze
    # Words that describe the paper itself ("monthly budget", "home insurance policy"), not where it is
    # or who holds it, so the swap keeps "Close-up of" and "a worker's hand holding".
    DESCRIBING = "(?!(?:of|on|in|at|with|from|holds|over|under|beside|by|\\w+ing)\\b)".freeze
    # The things in a shot that are writing, swapped for something a drawing can show: "Close-up of a
    # computer screen displaying a monthly budget spreadsheet" becomes "Close-up of a pile of coins".
    # Paper becomes one of these (by scene, so a run of paperwork scenes doesn't all draw the same thing),
    # a chart stacks of coins.
    DRAWN_MONEY = [ "a pile of coins", "a piggy bank", "a worn leather wallet", "a glass jar of coins", "a set of house keys",
                    "a small cardboard house" ].freeze
    PAPER_WORDS = "(?:spreadsheets?|statements?|bills?|invoices?|receipts?|pay\\s?stubs?|payslips?|documents?|forms?|letters?|
                   newspapers?|headlines?|notebooks?|pages?|reports?|materials?|art(?:work)?|posters?|ads?|adverts?|flyers?|brochures?)".freeze
    PAPER = /\b(?:an?\s+|the\s+|various\s+)?(?:(?:stacks?|piles?|sheets?)\s+of\s+)?(?:#{DESCRIBING}[\w'-]+\s+){0,3}?#{PAPER_WORDS}
             (?:\s+#{PAPER_WORDS})*\b/ix
    # A book can be drawn: closed, with nothing on it. Its title and author never reach the prompt:
    # project 55's "a vintage book cover of 'The Millionaire Next Door' by Thomas J. Stanley" came out
    # with the title written on a box.
    BOOK_VIEWS = [ "a closed old book with a plain cover on a wooden desk", "a stack of old books with plain spines beside a cup of tea",
                   "a reader's hands holding a closed book with a plain cover", "an old book with a plain cover on a library shelf" ].freeze
    BOOK = /\b(?:an?\s+|the\s+)?(?:#{DESCRIBING}[\w'-]+\s+){0,3}?books?(?:\s+covers?)?\b/i
    TITLE = /(?:\s+(?:called|titled|entitled|named))?\s*(?:(?<=\s|\A)['‘][^'’]+['’]|[“"][^”"]+[”"])/
    AUTHOR = /\s+by\s+(?:[A-Z][\w.'-]*\.?\s*(?:and\s+)?)+/
    COVER_OF = /\b(?:front\s+)?covers?\s+of\s*/i
    GRAPHIC = /\b(?:an?\s+|the\s+)?(?:#{DESCRIBING}[\w'-]+\s+){0,3}?(?:charts?|graphs?|infographics?|diagrams?|icons?|timelines?)\b/i
    SCREEN = /\b(?:an?\s+|the\s+)?(?:computer\s+|phone\s+|laptop\s+|tv\s+)?(?:screens?|monitors?|apps?|dashboards?)\s+(?:showing|displaying|of)\s+/i
    # What's on a screen is writing: a device is drawn with its screen turned away. Project 53 asked for
    # "a raise notification email", "a real estate listing on a smartphone" and "a calculator displaying
    # monthly mortgage payments", and got fake words and digits.
    TURNED_AWAY = "with its screen turned away".freeze
    SCREEN_WORDS = "(?:emails?|notifications?|websites?|web\\s?pages?|homepages?|listings?|messages?|posts?)".freeze
    DEVICE = /\b(?:an?\s+|the\s+|their\s+|his\s+|her\s+)?(?:#{DESCRIBING}[\w'-]+\s+){0,2}?(?<device>laptop|computer|smartphone|phone|tablet)s?\b
              (?!\s+#{TURNED_AWAY})(?:\s+(?:showing|displaying|with)\s+[^,.;]*)?/ix
    ON_SCREEN = /\b(?:an?\s+|the\s+|their\s+)?(?:#{DESCRIBING}[\w'-]+\s+){0,3}?#{SCREEN_WORDS}(?:\s+#{SCREEN_WORDS})*\b
                 (?:\s+on\s+(?:an?|the|their)\s+(?:[\w'-]+\s+)?(?:laptops?|computers?|smartphones?|phones?|tablets?)\b)?(?:\s+with\s+[^,.;]*)?/ix
    # A person doing something with paper or a screen holds or looks at what replaces it instead.
    PAPER_VERB = /\b(?:signing|reading|writing|reviewing|sorting\s+through|studying|checking|filling\s+(?:in|out))\s+
                  (?=(?:[\w'-]+\s+){0,4}?#{PAPER_WORDS}\b)/ix
    SCREEN_VERB = /\b(?:reading|browsing|scrolling|checking)\s+(?=(?:an?|the|their)\s+(?:[\w'-]+\s+){0,3}?(?:#{SCREEN_WORDS}|laptops?|smartphones?|phones?)\b)/i
    CALCULATOR = /\b(calculators?)\s+(?:showing|displaying)\s+[^,.;]*/i
    # What the writing says: "showing the relationship between...", "with a highlighted raise amount".
    WHAT_IT_SAYS = /\s+(?:showing|displaying|highlighting|illustrating|listing|announcing|promoting|about|
                     with\s+(?:an?\s+)?highlighted)\b[^,.;]*/ix

    def drawable(intent)
      shot = intent.to_s.gsub(/\s*\([^)]*\)/, "").gsub(TITLE, "").gsub(AUTHOR, " ").gsub(COVER_OF, "")
      shot = shot.gsub(SCREEN_VERB, "looking at ").gsub(PAPER_VERB, "holding ")
      # By the shot, not the position, so two book scenes rarely draw the same view.
      shot = shot.gsub(BOOK, BOOK_VIEWS[Zlib.crc32(intent.to_s) % BOOK_VIEWS.size])
      shot = shot.gsub(SCREEN, "").gsub(ON_SCREEN, "a smartphone #{TURNED_AWAY}")
      shot = shot.gsub(DEVICE) { "a #{Regexp.last_match[:device]} #{TURNED_AWAY}" }
      shot = shot.gsub(CALCULATOR, '\\1 with a blank display')
      shot = shot.gsub(GRAPHIC, "stacks of coins of different heights")
      money = DRAWN_MONEY[position.to_i % DRAWN_MONEY.size]
      # "a monthly bill statement" is two paper words, one thing.
      shot = shot.gsub(PAPER, money).gsub(/#{Regexp.escape(money)}(?:\s+#{Regexp.escape(money)})+/, money).gsub(WHAT_IT_SAYS, "")
      without_writing(shot.squish)
    end

    # A picture idea showing violence, wounds or the dead. The planner is told never to plan them,
    # but project 42 still asked for "a soldier being hit in the face" and "a pile of corpses". Such a
    # scene shows the calm around its moment instead.
    # "Blood" as a body's measure (a blood glucose meter, blood pressure) and "bodies" as living ones
    # (how our bodies use sugar) aren't violence: project 66's health video had 6 of 19 scenes turned
    # into empty calm views by them, the narration drawn across each as scribbles.
    MEDICAL_BLOOD = /(?:\s+(?:sugar|glucose|pressure|tests?|samples?|levels?|cells?|vessels?|flow|types?|donors?|donations?|
                     work|meters?|counts?|readings?|stream|circulation|drawn?|draws?))/ix
    VIOLENT_SUBJECT = /\b(?:corpses?|(?:dead|lifeless|fallen)\s+bodies|piles?\s+of\s+bodies|bodies\s+(?:on|in|lying|piled)\b|
                       blood(?:y|ied)?(?!#{MEDICAL_BLOOD.source})|bleeding|gore|injur(?:y|ies|ed)|wound(?:s|ed)?|
                       (?:being|getting)\s+(?:hit|shot|killed|stabbed)|shot\s+in\s+the|hit\s+in\s+the|executions?|massacres?|
                       killing)\b/ix
    CALM_MOMENT = "A calm, wide view of the place and season of this moment, people small in the frame, with no " \
                  "fighting, weapons fired, injuries, blood or bodies in view:".freeze

    # A real person's AI image shows their moment rather than a posed portrait, which would pass for
    # their likeness (project 42's AI "Simo Häyhä" looked nothing like him). Their face may show: only
    # Islamic revered figures are hidden (the depiction rules).
    NOT_A_PORTRAIT = "Not a posed portrait.".freeze

    # In a story with a period (Project#period_look), the setting leads. Told the period's clothing, the
    # image model put a posed row of people in modern winter gear into nearly every scene, the village
    # and the memoir included (project 43). Faces may show, as in any documentary photograph.
    PORTRAIT_OF = /\b(?:an?\s+)?(?:portrait|close-up|headshot)\s+of\s+/i

    # Phrases that ask a drawn picture for writing: clauses like "with the formula written on it" go,
    # "handwritten" becomes "blank" and a diagram or formula becomes a simple drawing. The planner is
    # told to avoid them, but 3 of 17 scenes still asked for them (project 34), and each came out
    # with scribbled pseudo-words.
    WRITING_CLAUSE = /,?\s*(?:with|showing|that says|saying|reading|listing)\s+[^,.;]*?\b(?:written|writing|words?|text|labels?|
                      messages?|reminders?|formulas?|equations?|quotes?|slogans?|titles?|captions?|notes?)\b[^,.;]*/ix
    # "A bar chart" became "a bar simple drawing" (project 51) before the chart's kind was swapped with it.
    WRITING_SWAPS = { /\b(?:hand)?written\b/i => "blank", /\b(?:labell?ed)\b/i => "plain",
                      /\ban?\s+(?:animated\s+)?(?:(?:bar|pie|line|flow)\s+)?(?:diagram|chart|graph|infographic)\b/i => "a simple drawing",
                      /\b(?:animated\s+)?(?:(?:bar|pie|line|flow)\s+)?(?:diagram|chart|graph|infographic)\b/i => "simple drawing",
                      /\b(?:formula|equation)\b/i => "idea" }.freeze

    def without_writing(intent)
      text = intent.to_s.gsub(WRITING_CLAUSE, "")
      text = WRITING_SWAPS.reduce(text) { |result, (pattern, swap)| result.gsub(pattern, swap) }.squish.sub(/\s+\./, ".")
      text.sub(/\A[a-z]/, &:upcase)
    end

    # The narration without anything in quotation marks.
    # Ideas an image model can't draw, which the planner still wrote: "Show Edward VIII in a royal
    # setting, symbolizing his brief reign" (project 47).
    # "Reflecting" only after a comma (", reflecting his doubts"): "a woman reflecting while looking at her
    # meter" is what she does, and project 66's scene 18 shrank to "A woman." without it.
    VAGUE_CLAUSE = /,?\s*(?:symboli[sz]ing|representing|highlighting|illustrating|showcasing)\b[^.]*|,\s*reflecting\b[^.]*|
                    \b(?:an?\s+)?symbolic\s+representations?\s+of\s+|\bthe\s+(?:historical\s+)?context\s+of\s+/ix

    # Sums being written and letter or number patterns: asked for "a hand writing down the probability
    # calculation" or "the patterns HHT and TTH", the image model drew gibberish (the Penney's game video).
    SUMS = /\b(?:writing(?:\s+down)?|calculating|working\s+out|solving)\s+[^,.;]*?\b(?:(?:calculations?|probabilit(?:y|ies)|
            sums?|maths?|equations?)\b\s*)+(?:\bon\s+(?:(?:a|the)\s+)?(?:paper|notebook|board|whiteboard)\b)?/ix
    PATTERNS = /\b(?:the\s+)?(?i:patterns?|sequences?|letters?)\s+[A-Z0-9]{2,}(?:\s+(?i:and|or|vs\.?)\s+[A-Z0-9]{2,})*\b/

    def concrete(intent)
      intent.to_s.gsub(SUMS, "arranging coins ").gsub(PATTERNS, "coins in two rows").gsub(VAGUE_CLAUSE, "").sub(/\A\s*(?:show|display|depict)\s+/i, "").squish.sub(/\s+\.\z/, ".").upcase_first
    end

    # The place of the moment, for a shot that can't be drawn (writing, a question mark) or wasn't
    # planned. Told the narration instead ("But the mystery is the paper trail..."), the image model drew
    # people posing in a row (project 58, scenes 15 and 18).
    PLACE_SHOT = "Wide shot of %<place>s, as it was then, with no papers, signs or writing in view.".freeze

    # Not when the planner's place is itself a thing with writing on it: project 69's "a book cover,
    # 1975" became "Wide shot of a book cover... United States, 1964", drawn as a cover reading
    # "UNITED SIATES, 1964".
    def place_shot
      place = plan["place"].to_s.squish.sub(/\.\z/, "")
      format(PLACE_SHOT, place: place) if place.present? && !place.match?(WRITTEN_THING)
    end

    WRITTEN_THING = /\b(?:books?|covers?|pages?|letters?|documents?|newspapers?\s+pages?|front\s+pages?|posters?|signs?)\b/i

    # A shot of a closed book itself, nobody in it ("a book cover with martial arts imagery"): a closed book
    # with a plain cover (BOOK_VIEWS), as drawn looks already get, instead of the place.
    def book_shot?(intent)
      intent.match?(/\bbooks?\b/i) && !intent.match?(/\b(?:open|pages?|notes|handwrit\w*)\b/i) &&
        !intent.match?(Ai::ImageGenerator::PEOPLE_WORDS) && cast_in(intent).none?
    end

    def book_view(intent)
      "#{BOOK_VIEWS[Zlib.crc32(intent.to_s) % BOOK_VIEWS.size].upcase_first}."
    end

    # The era tag after the shot for a story set in the past; for one set today, the planner's place
    # ("a dining room, 2024"); a drawn look gets neither. It was the narration until project 66, where
    # FLUX klein drew it across 8 of 19 pictures as handwriting. A shot with nobody in it (an object, a building)
    # says "No people in view" and drops the era's clothes: told what "anyone in view" wears, FLUX klein
    # put people in suits and hats around a microphone, a church and a villa (project 48). A shot of a
    # real person is never empty, named or not: project 58 asked for "Medium shot of Gene Roddenberry...
    # No people in view" in 9 of 18 scenes, because no word of PEOPLE_WORDS was in them.
    def with_context(prompt, narration: false)
      return prompt if drawn_look?

      empty = !shows_real_person?(prompt) && plan["subject_type"] != "real_person" && !prompt.match?(Ai::ImageGenerator::PEOPLE_WORDS)
      period = period_for(prompt)
      return "#{prompt} #{without_people(period)}" if period && empty
      return "#{prompt} #{without_wear(period)}" if period && shows_real_person?(prompt) && !prompt.match?(CROWD)
      return "#{prompt} #{period}" if period
      return [ prompt, ("No people in view." if empty), setting ].compact.join(" ") if narration

      prompt
    end

    def setting
      place = plan["place"].to_s.squish.sub(/\.\z/, "")
      "Setting: #{place}." if place.present?
    end

    # The era tag without its sentence on what people wear, then "No people in view." before the rest.
    WEAR = /\b(?:anyone|wears?|wearing|dressed|clothes|clothing)\b/i

    def without_people(period)
      era, *rest = without_wear(period).split(/(?<=\.)\s+/)
      [ era, "No people in view.", *rest ].compact.join(" ")
    end

    # A shot of named people, not a crowd. Told what "anyone in view" wears, FLUX klein filled project
    # 59's test pictures with men in suits and fedoras around Jackie Robinson, and put a fedora on him
    # at bat. The shot says what they wear; the era and "Nothing modern" stay.
    CROWD = /\b(?:crowds?|fans|audiences?|spectators|onlookers|people|men|women|soldiers|troops|players|team(?:mates)?|
             groups?|reporters|journalists|officials|guests|workers|villagers|passengers|students)\b/ix

    # The era tag without its sentence on what people wear.
    def without_wear(period)
      period.split(/(?<=\.)\s+/).reject { |sentence| sentence.match?(WEAR) && !sentence.match?(/\ANothing modern/i) }.join(" ")
    end

    # Any of a cast member's names as a whole word, the longest first ("Martin Luther King Jr." before "King").
    def name_pattern(person)
      names = [ person["name"], *Array(person["also_called"]) ].compact_blank.sort_by { |name| -name.length }
      /(?<![[:alnum:]])(?:#{names.map { |name| Regexp.escape(name) }.join("|")})(?![[:alnum:]])/i
    end

    def without_quotes(narration)
      narration.to_s.gsub(/[“"][^”"]*[”"]/, "").squish
    end
end
