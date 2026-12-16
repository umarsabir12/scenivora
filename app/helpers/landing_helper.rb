module LandingHelper
  # The landing page's "Real output" tabs: briefs from the 2026-11-24 video type tests (projects 27-31)
  # with the opening paragraphs of the script each one produced, unedited, and how long its research
  # and script took. Those runs stopped at the script, so the look is a suggestion shown with its sample
  # picture, labelled as a sample on the page; each look is picked so its sample fits the brief.
  Example = Data.define(:key, :type, :minutes, :look, :brief, :seconds, :opening)

  EXAMPLES = [
    Example.new(key: "countdown", type: "countdown", minutes: 4, look: "cinematic", seconds: 72,
                brief: "The greatest cavalry charges in history",
                opening: [ "One charge came late in the day, down a slope, after a city had nearly been strangled by siege.",
                           "It gathered thousands of horsemen under one king, and within hours, an empire’s army was in retreat. " \
                           "Here are five of history’s greatest cavalry charges.",
                           "Number 5: The Charge of the Light Brigade, Balaclava, 1854." ]),
    Example.new(key: "mystery", type: "mystery", minutes: 4, look: "comic", seconds: 250,
                brief: "The Dyatlov Pass incident: nine hikers who left their tent in the night",
                opening: [ "The tent on Kholat Syakhl is being cut open from the inside.",
                           "Nine hikers crawl into the black wind without boots, without coats, and without the gear that " \
                           "could keep them alive.",
                           "Outside the Dyatlov group’s tent site, the temperature is somewhere near minus 25 to minus 40 Celsius." ]),
    Example.new(key: "motivation", type: "motivation", minutes: 3, look: "vintage", seconds: 58,
                brief: "Thomas Edison's factory fire of 1914, and what he did the next morning",
                opening: [ "What would you do if your life’s work burned in one night, while you stood close enough to see " \
                           "the sky turn red?",
                           "On December 9, 1914, Thomas A. Edison watched a catastrophic fire tear through his West Orange, " \
                           "New Jersey, laboratory complex." ]),
    Example.new(key: "explainer", type: "explainer", minutes: 4, look: "whiteboard", seconds: 73,
                brief: "How the liver repairs itself, and what slows it down",
                opening: [ "How can a liver lose a big piece, then build itself back? The surprising answer is that it " \
                           "usually does not grow a brand-new organ. It wakes up the liver cells already there." ]),
    Example.new(key: "sleep", type: "sleep", minutes: 4, look: "watercolor", seconds: 45,
                brief: "A quiet day in the markets of 14th-century Cairo",
                opening: [ "Settle now into a slower breath, and let the narrow shaded market street of 14th-century Cairo " \
                           "come softly into view, under pale morning light along the Qasaba.",
                           "Cairo had been founded in 969 as a Fatimid capital, and by this century its old palace " \
                           "district, Bayn al-Qasrayn, had become a busy heart of trade." ])
  ].freeze

  # The clips under the hero: an open-world game style drive (FLUX 3 Video) and a fox (MiniMax H3
  # Lite, from the 3D animated look's sample), both made for this page on 2026-11-24, and Video studio
  # creations 6 and 5 (2026-11-18), re-encoded for the web into
  # app/assets/videos at 1280x720 without sound, with a poster frame.
  Clip = Data.define(:file, :look, :engine, :details, :prompt)

  CLIPS = [
    Clip.new(file: "open-world-drive", look: "Cinematic film still", engine: "FLUX 3 Video", details: "5 s · 720p",
             prompt: "A red sports car racing down a palm-lined coastal boulevard at sunset, like an open-world game"),
    Clip.new(file: "cavalry-cinematic", look: "Cinematic film still", engine: "FLUX 3 Video", details: "5 s · 720p",
             prompt: "Ottoman cavalry thundering across a dusty plain at golden hour"),
    Clip.new(file: "fox-3d-animated", look: "3D animated", engine: "MiniMax H3 Lite", details: "5 s · 768p",
             prompt: "A curious young fox walking through a glowing forest at dusk"),
    Clip.new(file: "cavalry-oil-painting", look: "Oil painting", engine: "Wan 3.0", details: "5 s · 720p",
             prompt: "The same cavalry charge as a moving oil painting")
  ].freeze

  # First under Video studio on the home page: a user's Video studio clip on Kling 2.6 Pro (5 s at
  # 1080p with sound, creation 28, 2026-12-02, $0.70), re-encoded at 720p without sound.
  CREATURE_CLIP = Clip.new(file: "creature-battlefield", look: "Cinematic film still", engine: "Kling 2.6 Pro",
                           details: "5 s · 1080p · with sound",
                           prompt: "A colossal creature charges across a rocky battlefield, sending armored warriors sprawling")

  # The home page's looks that play animated: each look's sample picture turned into a 5-second clip in
  # Video studio (Draft, MiniMax H3 Lite, 768p, creations 23-26, 2026-12-01, $0.10 each), re-encoded
  # into app/assets/videos/look-<look>.mp4 at 960 wide without sound, with a poster frame.
  ANIMATED_LOOKS = %w[watercolor anime clay pixel].freeze

  # The home page's film: four shots of a user's Thermopylae film from Video studio's Film tab (Draft,
  # 480x832, creations 12, 17, 18 and 19, 2026-11-24), re-encoded into app/assets/videos without sound.
  FilmShot = Data.define(:file, :caption)
  FILM_SHOTS = [
    FilmShot.new(file: "thermopylae-arrows", caption: "Arrows darken the sky above the pass"),
    FilmShot.new(file: "thermopylae-torches", caption: "Night: torches on the mountain path"),
    FilmShot.new(file: "thermopylae-leonidas", caption: "Dawn: Leonidas faces the Persian army"),
    FilmShot.new(file: "thermopylae-helmet", caption: "Sunset: a helmet on an empty shield")
  ].freeze

  # A finished YouTube video, played with sound on both landing pages: the first 45 s (scenes 1-4,
  # cut where scene 5 starts, after the narration's last word) of project 42's render (2026-11-30,
  # 4 min documentary, Documentary photo look, Onyx), re-encoded at 720p, 128k AAC, -16.4 LUFS, into
  # app/assets/videos/sample-simo-hayha.mp4 with a poster frame. The credits are those scenes'
  # pictures and the music, checked against the frames that play; CC BY and BY-SA need them shown
  # beside the video.
  SampleVideo = Data.define(:file, :title, :type, :minutes, :seconds, :credits)
  Credit = Data.define(:what, :author, :license, :url)

  SAMPLE_VIDEO = SampleVideo.new(
    file: "sample-simo-hayha", title: "Simo Häyhä: the Finnish sniper of the Winter War", type: "documentary",
    minutes: 4, seconds: 45,
    credits: [
      Credit.new(what: "The war in winter (RIA Novosti archive 284)", author: "Oleg Knorring", license: "CC BY-SA 3.0",
                 url: "https://commons.wikimedia.org/wiki/File:RIAN_archive_284_The_war_in_winter.jpg"),
      Credit.new(what: "A Finnish farmstead", author: "AI image made by Scenivora", license: nil, url: nil),
      Credit.new(what: "Soviet tracks during the chase", author: "Unknown author", license: "Public domain",
                 url: "https://commons.wikimedia.org/wiki/File:Soviet_tracks_during_chase.jpg"),
      Credit.new(what: "A Finnish guard during the Battle of Salla", author: "Finnish Wartime Photograph Archive (sa-kuva.fi)",
                 license: "CC0", url: "https://commons.wikimedia.org/wiki/File:A_Finnish_guard_during_the_Battle_of_Salla.jpg"),
      Credit.new(what: "Music: Landforms", author: "Infraction (No Copyright Music)", license: "CC BY 3.0",
                 url: "https://commons.wikimedia.org/wiki/File:Infraction_-_Landforms.opus"),
      Credit.new(what: "Narration", author: "AI voice (Onyx)", license: nil, url: nil)
    ]
  ).freeze

  # One line per look for the "Any style" cards, in Ai::ImageGenerator::LOOKS order.
  LOOK_BLURBS = {
    "photo" => "Checked archive pictures first, with AI scenes in the same documentary feel for the gaps.",
    "cinematic" => "Moody, film-lit frames for true crime, mysteries and the big moments of a story.",
    "vintage" => "Grainy black and white that sits beside real archive photos.",
    "illustration" => "Oil paintings for history, and the way real people are shown: never as a fake photo.",
    "watercolor" => "Soft ink and wash for calm stories, travel and sleep videos.",
    "stickman" => "Simple stick figures that make an explainer quick to follow.",
    "whiteboard" => "Hand-drawn sketches, like a teacher drawing while they talk.",
    "cartoon" => "Bright, flat 2D cartoons for light topics and young audiences.",
    "anime" => "Anime frames for drama, sport and character stories.",
    "comic" => "Bold ink and colour panels for action, mysteries and heroes.",
    "animated_3d" => "Soft, rounded 3D scenes like an animated feature.",
    "clay" => "Handmade clay scenes with a stop-motion feel.",
    "pixel" => "Retro pixel art for gaming, tech and internet stories."
  }.freeze

  # "1 min 12 s" for 72.
  def landing_duration(seconds)
    seconds < 60 ? "#{seconds} s" : "#{seconds / 60} min #{seconds % 60} s"
  end

  # The render's target loudness, read from the mix's filter so the page can't drift from it.
  def landing_loudness
    "#{Media::Ffmpeg::LOUDNESS[/I=(-?\d+)/, 1].to_i.to_s.sub("-", "−")} LUFS"
  end
end
