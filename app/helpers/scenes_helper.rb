module ScenesHelper
  SOURCE_BADGES = {
    "wikimedia_commons" => [ "Commons", "bg-sky-500/15 text-sky-300" ],
    "wikipedia_article" => [ "Wikipedia", "bg-sky-500/15 text-sky-300" ],
    "commons_category" => [ "Commons", "bg-sky-500/15 text-sky-300" ],
    "commons_depicts" => [ "Commons", "bg-sky-500/15 text-sky-300" ],
    "pixabay" => [ "Pixabay", "bg-emerald-500/15 text-emerald-300" ],
    "upload" => [ "Upload", "bg-zinc-700 text-zinc-200" ],
    "ai" => [ "AI", "bg-violet-500/15 text-violet-300" ]
  }.freeze

  CHECK_BADGES = {
    "verified" => [ "✓ Checked", "bg-emerald-500/15 text-emerald-300" ],
    "chosen" => [ "Your choice", "bg-zinc-700 text-zinc-200" ],
    "ai_suggested" => [ "AI image suggested", "bg-violet-500/15 text-violet-300" ],
    "filler" => [ "Filler", "bg-zinc-700 text-zinc-200" ],
    "unchecked" => [ "Not checked", "bg-amber-400/15 text-amber-300" ],
    "ai_flagged" => [ "⚠ Check this AI picture", "bg-amber-400/25 text-amber-200 ring-1 ring-amber-400/60" ]
  }.freeze

  # Whether the scene's picture passed the AI check, was picked by the user, or still needs attention.
  # None for an AI picture or clip: its "AI" source badge says it all, and the check it replaced
  # (a filler, a suggestion) no longer applies; unless the AI picture check flagged it.
  def media_check_badge(scene)
    key = scene.media_check
    image = scene.selected_image
    return if image&.ai? && key != "ai_flagged"
    key = "unchecked" if key.nil? && image && !image.stored_file?
    label, classes = CHECK_BADGES[key]
    tag.span(label, class: "rounded-md px-1.5 py-0.5 font-medium #{classes}", title: scene.media_note) if label
  end

  PRODUCTION_LABELS = {
    "writing" => "Researching the topic and writing the script",
    "pictures" => "Finding and checking a picture for each scene",
    "ai_images" => "Starting AI images where no real picture fits"
  }.freeze

  # [label, :done | :current | :waiting] for each step of "Create video"; a failed run has :failed for
  # the step it stopped at (the first, for a run from before that was recorded).
  def production_steps(project)
    failed = project.production_step == "failed"
    step = failed ? project.settings.dig("production", "failed_at") : project.production_step
    current = Project::PRODUCTION_STEPS.index(step) || 0
    Project::PRODUCTION_STEPS.each_with_index.map do |name, index|
      state = if index < current then :done
      elsif index == current then failed ? :failed : :current
      else :waiting
      end
      [ PRODUCTION_LABELS.fetch(name), state ]
    end
  end

  def format_timecode(milliseconds)
    total_seconds = milliseconds / 1000
    format("%d:%02d", total_seconds / 60, total_seconds % 60)
  end

  # A still to show for any candidate: the image itself, or a video's poster frame. An AI clip (the
  # video hook) shows a frame of its own; one made without it shows the picture it replaced, else the
  # look's sample.
  def scene_image_src(image)
    return rails_blob_path(image.poster, disposition: "inline") if image.video? && image.poster.attached?
    return image.poster_url.presence || image.image_url.presence || asset_path("looks/illustration.jpg") if image.video?

    image.stored_file? ? rails_blob_path(image.file, disposition: "inline") : image.image_url
  end

  # The part of a source video the scene will use, as a media fragment for the preview player.
  def scene_video_preview_src(image, scene)
    start = image.clip_start_ms.to_i / 1000.0
    source = image.stored_file? ? rails_blob_path(image.file, disposition: "inline") : image.image_url
    "#{source}#t=#{format("%.1f", start)},#{format("%.1f", start + scene.duration_ms / 1000.0)}"
  end

  def image_source_badge(image)
    label, classes = SOURCE_BADGES.fetch(image.provider, [ image.provider.humanize, "bg-zinc-700 text-zinc-200" ])
    label = "#{label} video" if image.video?
    tag.span(label, class: "rounded-md px-1.5 py-0.5 font-medium #{classes}")
  end

  def scene_image_counts(scenes)
    selected = scenes.map(&:selected_image)
    { free: selected.count { |image| image && !image.stored_file? && !image.video? },
      videos: selected.count { |image| image&.video? && !image.filler? },
      fillers: selected.count { |image| image&.filler? },
      uploaded: selected.count { |image| image&.upload? },
      ai: selected.count { |image| image&.ai? },
      missing: selected.count(&:nil?) }
  end

  def small_button_classes
    "#{secondary_button_classes} px-3 py-1.5 text-xs"
  end
end
