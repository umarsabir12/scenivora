# The opening clip every video has: a 10-second AI clip that replaces scene 1's picture, so the video
# opens with movement, in the look the app picks (Project#ai_hook_look: painted when scene 1 is about
# a real person). Made from text, never by animating an archive photo, so a real person's picture is
# never turned into footage of them. AI Enhance first turns the scene's plan into a shot with motion.
# A frame from its middle goes through the AI picture check; a clip that fails it isn't used: scene 1
# keeps its picture and the clip waits in its swap panel, since the check is sometimes wrong. Credits were charged when it was queued and are refunded if it fails.
class GenerateHookJob < ApplicationJob
  queue_as :default
  around_perform { |job, run| job.arguments.first.time_step!("opening_clip", &run) }

  def perform(project, engine_key, seconds, quality, credits)
    scene = project.scenes.first
    engine = CreationModels.find_video(engine_key)
    raise Ai::Error, "Unknown video engine #{engine_key}" unless scene && engine

    project.check_budget!("The opening clip")

    selected_before = scene.selected_image

    idea = scene.suggested_ai_prompt
    shot = Ai::PromptEnhancer.new.call(prompt: idea, duration: seconds, shape: project.ai_shape)
    project.api_usages.create!(provider: shot.provider, operation: "enhance_prompt", units: 1, cost_usd: shot.cost_usd)
    clip = Ai::VideoGenerator.new(spec: engine).call(prompt: shot.prompt, style: project.ai_hook_look, shape: project.ai_shape,
                                                     duration: seconds, resolution: quality, sound: false,
                                                     real_person: scene.shows_real_person?(idea), custom_style: project.custom_look)
    project.api_usages.create!(provider: clip.provider, operation: "ai_hook", units: seconds, cost_usd: clip.cost_usd)
    frame = middle_frame(project, clip, seconds)
    problem = check(project, scene, frame, shot.prompt, idea) if frame

    image = scene.images.build(provider: SceneImage::AI_PROVIDER, media_type: "video", credit: "AI video",
                               license: "AI video", prompt: shot.prompt, poster_url: poster_for(selected_before))
    image.file.attach(io: StringIO.new(clip.video), filename: "scene-#{scene.id}-hook.mp4", content_type: clip.content_type)
    image.poster.attach(io: StringIO.new(frame), filename: "scene-#{scene.id}-hook.jpg", content_type: "image/jpeg") if frame
    image.save!
    # Kept but not picked: project 49's clip was turned down for "nothing modern" with nothing modern in it.
    raise Ai::Error, "it didn't pass the picture check (#{problem}). It's in scene 1's swap panel if you want it anyway" if problem
    # A picture the user picked meanwhile stays picked; the clip waits in the swap panel.
    scene.update!(media_note: SceneImage::READY_IN_PANEL) unless image.select_unless_changed!(selected_before)

    project.merge_settings!({ "ai_images" => true, "hook" => { "status" => "done", "credits" => credits } })
  rescue StandardError => e
    Rails.logger.error("AI video hook failed for project #{project.id}: #{e.class}: #{e.message}")
    project.user.grant_credits!(credits, reason: "ai_hook_refund", project: project)
    project.merge_settings!({ "hook" => { "status" => "failed", "error" => e.is_a?(Ai::Error) ? Ai::Error.for_user(e.message) : "The AI video hook failed." } })
    fill_scene_one(project)
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ project, :scenes ])
  end

  private
    # Scene 1 was left without an AI image for the clip (ProduceVideoJob#start_ai_images); with the clip
    # failed and no real picture (none, or the filler shown while waiting), it gets its AI image now, or
    # a note when credits are short.
    def fill_scene_one(project)
      first = project.scenes.reload.first
      shown = first&.selected_image
      return unless first && (shown.nil? || shown.filler?) && first.ai_suggested? && !first.ai_generating?

      first.start_ai_image!(project.user.reload, first.suggested_ai_prompt)
    rescue User::InsufficientCredits
      first.update!(media_note: "Scene 1 still needs a picture: not enough credits for its AI image.")
    rescue Project::OverBudget => e
      first.update!(media_note: "Scene 1 still needs a picture. #{e.message}")
    end

    # A frame from the middle of the clip, or nil when ffmpeg can't read one (the clip is then used unchecked).
    def middle_frame(project, clip, seconds)
      Dir.mktmpdir("hook-check") do |dir|
        video = File.join(dir, "clip.mp4")
        File.binwrite(video, clip.video)
        File.binread(Media::Ffmpeg.new.frame_at(video, File.join(dir, "frame.jpg"), seconds: seconds / 2.0))
      end
    rescue Media::Ffmpeg::Error => e
      Rails.logger.warn("Opening clip check skipped for project #{project.id}: #{e.message}")
      nil
    end

    # What's wrong with a frame from the middle of the clip, by the AI picture check (project 40's opening
    # was a modern suburb at sunset for a 1918 story), or nil. A check that can't run lets the clip through.
    # shot: the enhanced prompt the clip was made from. idea: the scene's own prompt, which names its people.
    def check(project, scene, jpeg, shot, idea)
      check = begin
        Ai::AiPictureCheck.new.call(jpeg: jpeg, narration: scene.text, period: scene.period_for(idea), look: project.ai_hook_look,
                                     shot: shot, people: scene.people_notes(idea), fiction: scene.fiction?)
      rescue Ai::OutOfCredits
        raise
      rescue Ai::Error => e
        Rails.logger.warn("Opening clip check skipped for project #{project.id}: #{e.message}")
        return
      end
      project.api_usages.create!(provider: Ai::TextGenerator::PROVIDER, operation: "ai_image_check", units: check.total_tokens,
                                 cost_usd: check.cost_usd)
      (check.problem.presence || "no reason given") unless check.ok
    end

    # The picture the clip replaces, shown as its poster on the storyboard.
    def poster_for(image)
      return if image.nil?
      return image.poster_url if image.video?
      return Rails.application.routes.url_helpers.rails_blob_path(image.file, only_path: true) if image.stored_file?

      image.image_url
    end
end
