# "Create video": researches and writes the script, lays it out as storyboard scenes, finds and
# checks a picture for each, and starts an AI image (paid in credits) for every scene where no real
# picture fits, while the user's credits last, then the extras asked for: an AI video
# hook for scene 1 and an AI thumbnail. The user then edits the storyboard before the voice is made.
# Progress is kept in settings["production"] and shown on the storyboard page.
class ProduceVideoJob < ApplicationJob
  queue_as :default

  FAILED = "Creating the video failed. Try again.".freeze
  # The AI provider account (not the user's credits) has run out, so trying again now won't help.
  OUT_OF_CREDITS = "Our AI provider has run out of credit for now (not your credits), so the video couldn't be made. Try again later.".freeze

  # run: the id Project#start_production! gave this run. A run that isn't the project's latest stops at
  # once; the same run again (the worker restarted mid-run) skips the steps it already finished
  # (settings["production_run"]["done"]), so the script isn't written and paid for twice.
  def perform(project, run = nil)
    return if run && project.settings.dig("production_run", "id") != run

    project.merge_settings!(remove: [ "timings" ]) unless done?(project, run, "script")
    project.time_step!("to_storyboard") do
      advance(project, "writing")
      if project.media_first?
        step(project, run, "research") { paid(project, "Research") { ScriptWriter.new.research(project) } }
        step(project, run, "catalog") { paid(project, "The picture catalog") { project.time_step!("catalog") { PictureCatalog.new.build(project) } } }
      else
        project.merge_settings!(remove: %w[catalog catalog_key])
      end
      step(project, run, "script") { paid(project, "The script") { ScriptWriter.new.write(project) } }
      step(project, run, "scenes") { paid(project, "The storyboard") { build_storyboard(project) } }
      return finish_board(project, run) if project.board?

      advance(project, "pictures")
      step(project, run, "shots") { paid(project, "Picking pictures") { project.time_step!("shots") { PictureCatalog.new.assign(project) } } } if project.media_first?
      paid(project, "Finding pictures") { FindSceneImagesJob.perform_now(project) }

      advance(project, "ai_images")
      write_period_look(project)
      write_cast(project)
      # Each once per run: a run that goes on after a stop doesn't charge for the clip or thumbnail again.
      note = [ story_note(project), start_ai_images(project), step(project, run, "opening") { start_opening(project) },
               step(project, run, "thumbnail") { project.start_ai_thumbnail! } ].compact.join(" ").presence

      project.merge_settings!({ "production" => { "step" => "done", "note" => note }.compact }, status: :script_ready)
    end
  rescue StandardError => e
    Rails.logger.error("Creating the video failed for project #{project.id}: #{e.class}: #{e.message}")
    error = case e
    when Ai::OutOfCredits then OUT_OF_CREDITS
    when Project::OverBudget then e.message
    else FAILED
    end
    # The step it stopped at, so the storyboard can show what was finished and what wasn't.
    failed_at = project.production_step.presence_in(Project::PRODUCTION_STEPS)
    project.merge_settings!({ "production" => { "step" => "failed", "error" => error, "failed_at" => failed_at }.compact })
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ project, :scenes ])
  end

  private
    def done?(project, run, name)
      run.present? && Array(project.settings.dig("production_run", "done")).include?(name)
    end

    # Runs a step once per run: skipped when this run already finished it, recorded when it finishes.
    # Returns the block's value (nil when skipped).
    def step(project, run, name)
      return if done?(project, run, name)

      result = yield
      return result unless run

      project.with_lock do
        current = project.settings["production_run"].to_h
        next unless current["id"] == run

        project.update!(settings: project.settings.merge("production_run" => current.merge("done" => Array(current["done"]) | [ name ])))
      end
      result
    end

    # A paid step runs only while the project is under its cost cap (Project#check_budget!).
    def paid(project, what)
      project.check_budget!(what)
      yield
    end

    def advance(project, step)
      project.merge_settings!({ "production" => { "step" => step } })
      Turbo::StreamsChannel.broadcast_refresh_to([ project, :scenes ])
    end

    # The script's paragraphs become the scenes, timed from their words until the voice exists.
    # A new storyboard needs a new voice, so the old one is no longer confirmed, and its people are
    # described again (write_cast).
    def build_storyboard(project)
      Scene.transaction do
        project.scenes.destroy_all
        StoryboardScenes.new(project.latest_script.body, words_per_minute: project.words_per_minute, short: project.short?,
                                                         first_max_ms: project.first_scene_max_ms).scenes.each do |scene|
          project.scenes.create!(position: scene.position, text: scene.text, start_ms: scene.start_ms,
                                 duration_ms: scene.duration_ms, search_query: Scene.query_for(scene.text))
        end
        project.voice_track&.update!(confirmed_at: nil)
        project.merge_settings!({ "storyboard" => true }, remove: [ "scene_key", "cast" ])
      end
    end

    # A teaching board needs no pictures: its board is planned and each scene gets a still of it
    # (Board::Storyboard). No opening clip either: the board's first lines are the opening.
    def finish_board(project, run)
      advance(project, "pictures")
      step(project, run, "board") { paid(project, "The board") { project.time_step!("board") { Board::Storyboard.new(project).plan! } } }
      project.merge_settings!({ "production" => { "step" => "done", "note" => story_note(project) }.compact }, status: :script_ready)
    end

    # Tells the user when the research found no reliable source for the brief's own story, so they
    # know the script tells it as a story rather than as fact.
    def story_note(project)
      check = project.settings.dig("research", "story_check")
      return unless check.is_a?(Hash) && check["status"] == "unverified"

      "The story in your brief couldn't be verified, so the script tells it as a story, not as fact. #{check["note"]}".strip
    end

    # How the story's period looks, for every AI picture's prompt (Ai::PeriodLook), written once from
    # the research before any AI picture or opening clip is made. Only for a story set in the past
    # (a year before 2000, Media::Fillers.historical?): a modern topic (a morning stretch routine) has no
    # period, and its "Never: modern clothing" would push today's people out of today's pictures. A
    # drawn look gets none either: its pictures are simple drawings with no era to get wrong.
    def write_period_look(project)
      research = project.settings["research"]
      return if research.blank? || project.period_look || Ai::ImageGenerator::DRAWN_LOOKS.include?(project.image_look)
      return unless Media::Fillers.historical?(project.prompt, *Array(research["facts"]))

      result = Ai::PeriodLook.new.call(topic: project.prompt, research: research)
      project.api_usages.create!(provider: Ai::TextGenerator::PROVIDER, operation: "period_look",
                                 units: result.total_tokens, cost_usd: result.cost_usd)
      project.merge_settings!({ "period_look" => result.text })
    rescue Ai::OutOfCredits
      raise
    rescue Ai::Error => e
      Rails.logger.warn("Period look failed for project #{project.id}: #{e.message}")
    end

    # How the real people the scenes name look (Ai::CastNotes), written once before any AI picture or the
    # opening clip, so each shows them the same way. Not for a video that hides people (the Islamic
    # depiction rules). A failed call leaves the pictures to be made as before.
    def write_cast(project)
      return if project.settings.key?("cast") || project.scenes.none? { |scene| scene.depiction == "normal" }
      return unless (project.settings["topic_depiction"].presence || "normal") == "normal" && project.required_depiction == "normal"

      result = Ai::CastNotes.new.call(topic: project.prompt, scenes: project.scenes.map(&:text), research: project.settings["research"])
      project.api_usages.create!(provider: Ai::TextGenerator::PROVIDER, operation: "cast_notes", units: result.total_tokens,
                                 cost_usd: result.cost_usd)
      project.merge_settings!({ "cast" => result.people })
    rescue Ai::OutOfCredits
      raise
    rescue Ai::Error => e
      Rails.logger.warn("Cast notes failed for project #{project.id}: #{e.message}")
    end

    # The opening clip every video has (Project#start_ai_hook!). When it can't start (too few credits),
    # scene 1 gets the AI image it was left without, if it needs one. Returns the clip's note, if any.
    def start_opening(project)
      note = project.start_ai_hook!
      first = project.scenes.first
      first.start_ai_image!(project.user, first.suggested_ai_prompt) if note && first&.ai_suggested? && !first.ai_generating?
      note
    rescue User::InsufficientCredits, Project::OverBudget
      note
    end

    # AI images for every scene no real picture fits, in order, while the user's credits last and under the project's cost cap (no other cap:
    # on Runware an image costs us about $0.001). Scene 1 is skipped when an AI video hook will
    # replace it. Returns a note for the user when some were left for later.
    def start_ai_images(project)
      scenes = project.scenes.reload
      waiting = scenes.select(&:ai_suggested?)
      waiting -= [ scenes.first ] if scenes.first&.depiction == "normal"
      started = 0
      reason = "not enough credits"
      waiting.each do |scene|
        started += 1 if scene.start_ai_image!(project.user, scene.suggested_ai_prompt)
      rescue User::InsufficientCredits
        break
      rescue Project::OverBudget
        reason = format("the video reached its $%.2f limit", Project::COST_CAP_USD)
        break
      end

      left = waiting.size - started
      return if left.zero?

      verb = left == 1 ? "still needs" : "still need"
      "#{ActionController::Base.helpers.pluralize(left, "scene")} #{verb} an AI image (#{reason})."
    end
end
