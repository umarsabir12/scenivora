module AdminHelper
  # The server status page (Beszel) runs at status.<APP_HOST> beside the app; STATUS_URL overrides it. Nil where
  # there is none (development), so the top bar shows no "Server" link.
  def server_status_url
    ENV["STATUS_URL"].presence || ("https://status.#{ENV["APP_HOST"]}" if ENV["APP_HOST"].present?)
  end

  # A provider cost: cents show to a tenth ($0.374), dollars to the cent ($12.40).
  def usd(amount)
    number_to_currency(amount.to_d, precision: amount.to_d.abs < 1 ? 3 : 2)
  end

  # A project's kind for the admin tables: "Short · Motivation" or "Long · Documentary".
  def project_kind(project)
    "#{project.short? ? "Short" : "Long"} · #{project.video_type.name}"
  end

  # A project's recorded step times (Project#time_step!): the time to the storyboard, and every step
  # for the tooltip ("Research 12 s · Script 18 s ...").
  STEP_NAMES = { "research" => "Research", "script" => "Script", "scene_plan" => "Scene plan", "picture_library" => "Picture library",
                 "picture_search" => "Picture search", "picture_check" => "Picture check", "picture_retry" => "Second try",
                 "ai_images" => "AI pictures", "opening_clip" => "Opening clip", "thumbnail" => "Thumbnail", "voice" => "Voice",
                 "music" => "Music", "render" => "Render", "details" => "YouTube details" }.freeze

  def duration(seconds)
    seconds = seconds.to_f.round
    seconds < 60 ? "#{seconds} s" : "#{seconds / 60} min #{seconds % 60} s"
  end

  def step_times(project)
    timings = project.settings["timings"]
    return unless timings.is_a?(Hash) && timings.any?

    [ timings["to_storyboard"] && duration(timings["to_storyboard"]),
      STEP_NAMES.filter_map { |key, name| "#{name} #{duration(timings[key])}" if timings[key] }.join(" · ") ]
  end

  def youtube_uploaded?(project)
    project.settings.dig("youtube_upload", "status") == "done"
  end
end
