# Video studio's Film Agent tab: starts a film the agent plans from the user's brief (Film.direct!,
# DirectFilmJob), with the engine, look, shape, quality and sound picked here. The plan is free; the
# takes are charged as they're made, so Start only checks the balance covers the estimate.
class FilmAgentsController < ApplicationController
  def create
    attributes = params.expect(film_agent: [ :brief, :seconds, :model_key, :style, :shape, :resolution, :sound, :test_first, { character_ids: [] } ])
    model = CreationModels.find("video", attributes[:model_key])
    return redirect_to(agent_tab, alert: "Describe the film first.") if attributes[:brief].blank?
    return redirect_to(agent_tab, alert: "Choose an engine.") unless model

    sound = attributes[:sound] == "1"
    test_first = attributes[:test_first] == "1"
    estimate = Film.agent_estimate(model: model, resolution: attributes[:resolution], sound: sound, seconds: attributes[:seconds].to_i, test_first: test_first)
    if estimate[:total] > current_user.credits_balance
      return redirect_to(agent_tab, alert: "This film needs about #{estimate[:total]} credits, and you have #{current_user.credits_balance}. Pick a shorter length or a cheaper engine.")
    end

    film = Film.direct!(current_user, brief: attributes[:brief], seconds: attributes[:seconds], model_key: model.key,
                                      options: { "style" => attributes[:style], "shape" => attributes[:shape], "resolution" => attributes[:resolution], "sound" => sound },
                                      test_first: test_first, characters: current_user.characters.where(id: Array(attributes[:character_ids])).to_a)
    redirect_to film_path(film), notice: "Planning your film. It takes about a minute and costs no credits."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to agent_tab, alert: e.record.errors.full_messages.to_sentence
  end

  private
    def agent_tab
      creations_path("video", anchor: "agent")
    end
end
