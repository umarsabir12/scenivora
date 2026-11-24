# Video studio's "Direct multiple clips": a film's page (its settings, shots and takes), and joining
# the chosen takes into one video. Takes are charged as clips (FilmShotsController#take); joining is free.
class FilmsController < ApplicationController
  before_action :set_film, except: :create

  def create
    redirect_to film_path(Film.open_for(current_user))
  end

  def show
    @models = CreationModels.for("video")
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

  private
    def set_film
      @film = current_user.films.find(params[:id])
    end
end
