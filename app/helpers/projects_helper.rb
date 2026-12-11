module ProjectsHelper
  STATUS_STYLES = {
    "draft" => "bg-zinc-800 text-zinc-300",
    "script_ready" => "bg-amber-400/15 text-amber-300",
    "voice_ready" => "bg-sky-400/15 text-sky-300",
    "scenes_ready" => "bg-violet-400/15 text-violet-300",
    "media_ready" => "bg-fuchsia-400/15 text-fuchsia-300",
    "rendering" => "bg-purple-400/15 text-purple-300",
    "rendered" => "bg-emerald-400/15 text-emerald-300"
  }.freeze

  # Literal class names so Tailwind picks them up.
  THUMBNAIL_GRADIENTS = [
    "from-amber-900/60 to-zinc-900",
    "from-sky-900/60 to-zinc-900",
    "from-rose-900/60 to-zinc-900",
    "from-emerald-900/60 to-zinc-900",
    "from-violet-900/60 to-zinc-900"
  ].freeze

  WIZARD_STEPS = %w[Storyboard Voice Render Publish].freeze
  # A storyboard project picks its voice in the storyboard's Voice pop-up, so it has no Voice step.
  STORYBOARD_STEPS = %w[Storyboard Render Publish].freeze

  # A project made with "Create video" is a storyboard project from the start, even when its run
  # stopped before the storyboard was laid out (Project#storyboard? is set then); only older projects
  # have a Voice step.
  def wizard_steps(project)
    project.storyboard? || project.settings.key?("production") ? STORYBOARD_STEPS : WIZARD_STEPS
  end

  def status_badge(project, id: nil)
    tag.span(project.status.humanize, id: id,
      class: "inline-flex items-center whitespace-nowrap rounded-full px-2.5 py-0.5 text-xs font-medium #{STATUS_STYLES.fetch(project.status)}")
  end

  def thumbnail_gradient(project)
    THUMBNAIL_GRADIENTS[project.id % THUMBNAIL_GRADIENTS.size]
  end

  # Wikimedia's thumbnail step for card pictures: sharp at card size without loading the original.
  COVER_WIDTH = 500
  # Wikimedia serves the same thumbnails from thumb.wikimedia.org, which loads when
  # upload.wikimedia.org doesn't (it timed out from the user's connection on 2026-11-18).
  WIKIMEDIA_THUMBS = %r{\Ahttps://upload\.wikimedia\.org/(?=wikipedia/commons/thumb/)}

  # The card picture: the first scene's picture, else the rendered thumbnail (a frame from the video,
  # which can carry burned-in captions), else nil. Wikimedia pictures load as a small thumbnail: the
  # originals can be many megabytes and some failed to load on the dashboard.
  def project_cover_src(project)
    if (image = project.cover_image)
      src = scene_image_src(image)
      image.stored_file? ? src : Ai::MediaCatalog.thumb_url(src, width: COVER_WIDTH).sub(WIKIMEDIA_THUMBS, "https://thumb.wikimedia.org/")
    elsif project.thumbnail.attached?
      rails_blob_path(project.thumbnail, disposition: "inline")
    end
  end

  # Path for a wizard step, or nil when the step is not reachable yet.
  def wizard_step_path(project, step)
    case step
    when "Storyboard" then project_scenes_path(project)
    when "Voice" then project_voice_path(project) if project.voice_available?
    when "Render" then project_render_path(project) if project.music_available?
    when "Publish" then project_publish_path(project) if project.rendered?
    end
  end

  def wizard_step_done?(project, step)
    case step
    when "Storyboard" then project.storyboard_approved?
    when "Voice" then project.music_available? && project.voice_track&.confirmed? || false
    when "Render" then project.rendered?
    when "Publish" then project.rendered? && project.yt_title.present?
    else false
    end
  end

  # A dashboard card's progress, from the project's status alone (no queries): each wizard step as
  # :done, :current or :waiting, and the next thing to do with where it is.
  ProjectProgress = Data.define(:steps, :action, :path)
  NEXT_ACTIONS = { "Storyboard" => "Review the storyboard", "Voice" => "Choose a voice", "Render" => "Render the video",
                   "Publish" => "Write the YouTube details" }.freeze

  def project_progress(project)
    done = { "Storyboard" => project.storyboard_approved?, "Voice" => project.music_available?,
             "Render" => project.rendered?, "Publish" => project.rendered? && project.yt_title.present? }
    current = wizard_steps(project).find { |step| !done[step] }
    steps = wizard_steps(project).map { |step| [ step, done[step] ? :done : (step == current ? :current : :waiting) ] }

    if project.producing?
      ProjectProgress.new(steps: steps, action: "Making the storyboard", path: project_scenes_path(project))
    elsif current
      ProjectProgress.new(steps: steps, action: NEXT_ACTIONS[current], path: wizard_step_path(project, current) || project_scenes_path(project))
    else
      ProjectProgress.new(steps: steps, action: "Ready to upload", path: project_publish_path(project))
    end
  end

  def reading_time_label(words)
    minutes = words / Project::WORDS_PER_MINUTE.to_f
    format("≈ %d:%02d", minutes.floor, ((minutes % 1) * 60).round)
  end

  # What "Create video" does and may cost, shown under the button.
  def create_video_note
    "Researches the topic, writes the script and finds a picture for every scene (about 5 to 10 minutes). " \
      "An AI image is made for any scene no real picture fits, #{pluralize(CreditPricing.ai_image, "credit")} each."
  end


  def target_length_options
    Project::TARGET_LENGTH_MINUTES.map { |minutes| [ "#{minutes} minutes", minutes ] }
  end
end
