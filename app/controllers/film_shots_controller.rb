# The shots of a Video studio film: add, edit, reorder and remove them, pick the take that goes in
# the film, and make a new take (a paid clip, charged and refunded like any Video studio clip).
# Removing a shot keeps its takes: they stay in My media.
class FilmShotsController < ApplicationController
  before_action :set_film
  before_action :set_shot, except: :create

  def create
    if @film.shots.size >= Film::MAX_SHOTS
      return redirect_to(film_path(@film), alert: "A film has at most #{Film::MAX_SHOTS} shots.")
    end

    shot = @film.shots.create!(duration: @film.model.durations.first, continues: @film.shots.any?)
    redirect_to film_path(@film, anchor: helpers.dom_id(shot))
  end

  def update
    attributes = params.expect(film_shot: %i[prompt duration continues take_id])
    if attributes.key?(:take_id) && @shot.takes.ready.none? { |take| take.id == attributes[:take_id].to_i }
      return redirect_to(film_path(@film), alert: "That take isn't ready.")
    end

    if @shot.update(attributes)
      redirect_to film_path(@film, anchor: helpers.dom_id(@shot))
    else
      redirect_to film_path(@film, anchor: helpers.dom_id(@shot)), alert: @shot.errors.full_messages.to_sentence
    end
  end

  def destroy
    return redirect_to(film_path(@film), alert: "A film needs at least one shot.") if @film.shots.one?

    @shot.destroy!
    redirect_to film_path(@film)
  end

  def move
    @shot.move!(params[:step].to_i.clamp(-1, 1))
    redirect_to film_path(@film, anchor: helpers.dom_id(@shot))
  end

  def take
    anchor = helpers.dom_id(@shot)
    return redirect_to(film_path(@film, anchor: anchor), alert: "Describe shot #{@shot.number} first.") if @shot.prompt.blank?
    if @shot.waiting_on_previous?
      return redirect_to(film_path(@film, anchor: anchor),
                         alert: "Shot #{@shot.number} starts where shot #{@shot.number - 1} ends: make a take of shot #{@shot.number - 1} first.")
    end

    creation = Creation.start!(current_user, @shot.take_attributes)
    if creation.persisted?
      redirect_to film_path(@film, anchor: anchor), notice: "Making a take of shot #{@shot.number}. #{helpers.pluralize(creation.credits_charged, "credit")} charged."
    else
      redirect_to film_path(@film, anchor: anchor), alert: creation.errors.full_messages.to_sentence
    end
  rescue User::InsufficientCredits
    redirect_to film_path(@film, anchor: anchor), alert: "You don't have enough credits for this. You have #{current_user.reload.credits_balance}."
  end

  private
    def set_film
      @film = current_user.films.find(params[:film_id])
    end

    def set_shot
      @shot = @film.shots.find(params[:id])
    end
end
