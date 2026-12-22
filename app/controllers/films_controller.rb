# Video studio's "Direct multiple clips": a film's page (its settings, shots and takes), and joining
# the chosen takes into one video. Takes are charged as clips (FilmShotsController#take); joining is free.
class FilmsController < ApplicationController
  before_action :set_film, except: :create

  def create
    redirect_to film_path(Film.open_for(current_user))
  end

  # The film's filmstrip and one shot open in the editor (?shot=id, else the first). A Film Agent
  # film with no shots yet shows the agent planning it, or why the plan failed.
  def show
    return render(:directing) if @film.shots.empty? && @film.directed?

    @models = CreationModels.for("video")
    @shot = @film.shots.find { |shot| shot.id == params[:shot].to_i } || @film.shots.first
    @films = current_user.films.recent.includes(shots: [ :takes, :start_image_attachment ]).limit(20).reject(&:untouched?)
    @characters = current_user.characters.recent.with_attached_picture
  end

  # The title and the shape (each shot has its own engine, look, quality and sound).
  def update
    attributes = params.expect(film: [ :title, { options: %i[shape] } ])
    if @film.change_settings!(title: attributes[:title], shape: attributes.dig(:options, :shape))
      redirect_to film_path(@film)
    else
      redirect_to film_path(@film), alert: @film.errors.full_messages.to_sentence
    end
  end

  def join
    return redirect_to(film_path(@film), alert: "Every shot needs a finished take first.") unless @film.joinable?

    @film.update!(status: :joining, error: nil)
    JoinFilmJob.perform_later(@film)
    redirect_to film_path(@film), notice: "Joining the takes. It's free and takes a few seconds."
  end

  # "Finals for all": a final take of every shot that can have one now (Film#finals_plan), charged
  # together up front. Shots that carry on from a shot still without a final take wait.
  def finals
    ready, waiting = @film.finals_plan
    return redirect_to(film_path(@film), alert: "Every shot already has a final take, or is being made.") if ready.empty?

    credits = ready.sum(&:credits)
    if credits > current_user.credits_balance
      return redirect_to(film_path(@film), alert: "Final takes of #{helpers.pluralize(ready.size, "shot")} need #{credits} credits, and you have #{current_user.credits_balance}.")
    end

    started = ready.count { |shot| Creation.start!(current_user, shot.take_attributes).persisted? }
    note = waiting.any? ? " #{waiting.size == 1 ? "Shot" : "Shots"} #{waiting.map(&:number).to_sentence} #{waiting.size == 1 ? "carries" : "carry"} on from a shot without a final take yet: make #{waiting.size == 1 ? "it" : "them"} after." : ""
    redirect_to film_path(@film), notice: "Making #{helpers.pluralize(started, "final take")}.#{note}"
  rescue User::InsufficientCredits
    redirect_to film_path(@film), alert: "You don't have enough credits for this. You have #{current_user.reload.credits_balance}."
  end

  private
    def set_film
      @film = current_user.films.find(params[:id])
    end
end
