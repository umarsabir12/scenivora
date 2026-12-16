# The kinds of video a project can be. A type sets how the script is built (its structure, how it
# ends, and what the research looks for), the tone and AI look the new-video form picks for it, and
# the narrator "Finish my video" uses (one of Ai::SpeechGenerator::VOICES). Everything after the
# script (storyboard, pictures, voice, render) is the same for every type.
VideoType = Data.define(:key, :name, :tagline, :tone, :look, :voice, :structure, :ending, :research, :example) do
  def self.all = self::TYPES

  # Whether the script opens on a hook (ScriptWriter::OPENING_RULES). A sleep story opens gently.
  def hook? = key != "sleep"
  def self.keys = all.map(&:key)
  def self.find(key) = all.find { |type| type.key == key.to_s }

  # A countdown's number of items for a video length: 3 for a Short (1 minute), 5 up to 4 minutes,
  # 7 up to 7, else 10.
  def self.countdown_items(minutes)
    if minutes.to_i <= 1 then 3
    elsif minutes.to_i <= 4 then 5
    elsif minutes.to_i <= 7 then 7
    else 10
    end
  end

  # The script's structure rules for a video of this length.
  def structure_for(minutes)
    structure.gsub("%{items}", self.class.countdown_items(minutes).to_s)
  end
end

class VideoType
  TYPES = [
    new(key: "documentary", name: "Documentary", tagline: "A true story, told from start to finish",
        tone: "documentary", look: "photo", voice: "michael",
        structure: <<~TEXT,
          - Hook: the first 15 seconds (roughly the first 35 words) must grab attention with the story's most surprising fact or a bold claim, said straight out.
          - Story: build a clear narrative with setup, rising tension, a turning point about halfway through, then payoff and a memorable closing takeaway.
        TEXT
        ending: "No abstract moral or \"legacy\" paragraphs. End on a concrete fact, place or image rather than a moral.",
        research: "Research the story the brief asks for: what happened, in order, with the people, places and dates.",
        example: "The Great Molasses Flood of 1919, the day a wave of syrup swept through Boston"),
    new(key: "explainer", name: "Explainer", tagline: "Teaches how or why something works, step by step",
        tone: "casual", look: "photo", voice: "heart",
        structure: <<~TEXT,
          - Hook: the first 15 seconds (roughly the first 35 words) state the most surprising part of the answer, or the result the viewer will get from it.
          - Teaching: build understanding one idea at a time, from simple to complex, each idea resting on the one before. Use an everyday comparison when an idea is abstract.
          - Plain words for a curious viewer with no background: at most four technical terms in the whole script, each explained in plain words the first time. Say what a thing does ("a growth signal", "scar-making cells") rather than its scientific name, and leave out molecules, receptors and pathways the viewer doesn't need to follow the idea.
          - Each paragraph explains one idea about something that can be shown (an organ, a cell, a machine, a place). Name the thing itself; never mention a diagram, chart, scan or picture.
        TEXT
        ending: "No abstract moral. End by answering what the opening promised, in one or two plain sentences.",
        research: "Research how and why it works: the mechanism, the causes, the key numbers, and the things involved that can be shown.",
        example: "How the liver repairs itself, and what slows it down"),
    new(key: "countdown", name: "Countdown", tagline: "A ranked list, counted down to number one",
        tone: "dramatic", look: "photo", voice: "fenrir",
        structure: <<~TEXT,
          - Hook: the first 15 seconds tease the number one item without naming it, and say how many items the list has.
          - Items: %{items} items, counted down from number %{items} to number one, the strongest last. Each item starts with its number ("Number %{items}: ...") and gets about the same time, with one concrete reason it earns its place.
          - No filler between items and no recap of the list at the end.
        TEXT
        ending: "No abstract moral. End on number one's strongest fact.",
        research: "Research enough candidates to rank: for each, the concrete facts that justify its place in the list.",
        example: "The greatest cavalry charges in history"),
    new(key: "motivation", name: "Motivation", tagline: "A lesson from a real life, told to move people",
        tone: "inspirational", look: "cinematic", voice: "michael",
        structure: <<~TEXT,
          - Hook: the first 15 seconds open on the hardest moment of a real person's struggle, said straight out.
          - Story: tell the real story behind the lesson (the setback, what they did, what it cost, what came of it), then draw the lesson from it plainly.
          - Speak to the viewer ("you") only in the hook and the ending; the middle tells the story.
        TEXT
        ending: "End with the lesson, said to the viewer in one or two sentences and tied to the story's facts. No clichés like \"never give up\" on their own.",
        research: "Research a real person's story behind the lesson: the setback, what they did, what it cost and what came of it, and what they said about it, attributed.",
        example: "Thomas Edison's factory fire of 1914, and what he did the next morning"),
    new(key: "mystery", name: "Mystery", tagline: "An unsolved case or strange event, building suspense",
        tone: "dramatic", look: "cinematic", voice: "george",
        structure: <<~TEXT,
          - Hook: the first 15 seconds open on the strangest moment of the case, told in the present tense.
          - Case: lay out what is known, in order, then the theories, each attributed to who holds it, with the evidence for and against.
          - Never present a theory as the solution unless it was proven.
        TEXT
        ending: "No abstract moral. End on what remains unknown, as a concrete question.",
        research: "Research the case: the known facts in order, the evidence, and the main theories with who holds them.",
        example: "The Dyatlov Pass incident: nine hikers who left their tent in the night"),
    new(key: "sleep", name: "Sleep story", tagline: "A calm, slow story to fall asleep to",
        tone: "calm", look: "watercolor", voice: "emma",
        structure: <<~TEXT,
          - Opening: no hook or shock. A gentle first paragraph that invites the listener to settle in, then the story.
          - Story: slow, flowing sentences about places, seasons and daily life; tell hard events gently and briefly, with no cliffhangers or suspense.
        TEXT
        ending: "End softly on a quiet image, and wish the listener a restful sleep in one sentence.",
        research: "Research the setting: the places, daily life, seasons and objects of the time, as well as what happened.",
        example: "A quiet day in the markets of 14th-century Cairo")
  ].freeze
end
