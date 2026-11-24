# Video studio's "Direct multiple clips": a film's page (its settings, shots and takes), and joining
# the chosen takes into one video. Takes are charged as clips (FilmShotsController#take); joining is free.
class FilmsController < ApplicationController
  before_action :set_film, except: :create

  def create
    film = Film.start!(current_user)
    redirect_to film_path(film)
  end

  def show
    @models = CreationModels.for("video")
  end

  # Title, or the settings every new take is made with.
  def update
    attributes = params.expect(film: [ :title, :model_key, { options: %i[style shape resolution sound] } ])
    if @film.change_settings!(title: attributes[:title], model_key: attributes[:model_key] || @film.model_key,
                              options: attributes[:options].to_h)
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
