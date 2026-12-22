# Film Agent: plans a film from its brief (Ai::FilmPlanner) and writes its shots: narration, scene,
# length, character, and whether each carries on from the shot before (it starts from that shot's
# last frame) or opens somewhere new or brings in a character for the first time (it needs its own
# start picture). Every shot gets the film's
# engine, look, quality and sound, so the cuts match. The plan is free to the user; its cost is
# recorded in ApiUsage. Progress is kept in the film's agent["step"] and shown on its page.
class DirectFilmJob < ApplicationJob
  queue_as :default

  FAILED = "The plan couldn't be written. Try again.".freeze

  def perform(film)
    return unless film.planning?

    plan_shots(film)
    advance(film, "planned")
  rescue StandardError => e
    Rails.logger.error("Film Agent failed for film #{film.id}: #{e.class}: #{e.message}")
    advance(film, "failed", error: e.is_a?(Ai::Error) ? Ai::Error.for_user(e.message) : FAILED)
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to([ film.user, :creations ])
  end

  private
    def plan_shots(film)
      characters = film.agent_characters
      result = Ai::FilmPlanner.new.call(brief: film.brief, seconds: film.agent["seconds"], durations: film.model.durations,
                                        characters: characters.map { |character| { "name" => character.name, "description" => character.description } })
      film.user.api_usages.create!(provider: Ai::TextGenerator::PROVIDER, operation: "film_plan", units: result.total_tokens,
                                   cost_usd: result.cost_usd)
      cast = characters.index_by(&:name)
      settings = film.options.slice(*FilmShot::SETTINGS)

      seen = Set.new
      Film.transaction do
        film.shots.destroy_all
        result.shots.each_with_index do |shot, index|
          # A character's face reaches the film only through a start picture drawn with their pictures:
          # a shot where they first appear gets one, even in the same place as the shot before.
          debut = shot.character && seen.add?(shot.character)
          made = film.shots.create!(position: index + 1, narration: shot.narration, prompt: shot.prompt, duration: shot.duration,
                                    model_key: film.model_key, options: settings, character: cast[shot.character],
                                    start_source: shot.continues && !debut ? "previous" : "image")
          # A new shot copies the character of the shot before; the plan's "nobody" stands.
          made.update!(character: nil) if made.character && cast[shot.character].nil?
        end
        film.update!(title: result.title)
      end
    end

    def advance(film, step, error: nil)
      film.update!(agent: film.agent.merge("step" => step, "error" => error).compact)
    end
end
