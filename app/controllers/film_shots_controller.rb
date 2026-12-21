# The shots of a Video studio film: add, edit, reorder and remove them, set their engine, look,
# quality and sound, set the start picture (upload, pick from My media, generate, or the last frame of
# the shot before), pick the take that goes in the film, and make a test clip or final take (paid
# clips, charged and refunded like any Video studio clip).
# Removing a shot keeps its takes: they stay in My media.
class FilmShotsController < ApplicationController
  before_action :set_film
  before_action :set_shot, except: %i[create reorder]

  def create
    if @film.shots.size >= @film.max_shots
      return redirect_to(film_path(@film), alert: "A film has at most #{@film.max_shots} shots.")
    end

    shot = @film.shots.create!(start_source: ("previous" if @film.shots.any?))
    redirect_to film_path(@film, shot: shot.id)
  end

  def update
    attributes = params.expect(film_shot: [ :prompt, :narration, :title, :duration, :model_key, :start_source, :start_image, :start_creation_id, :take_id, :character_id,
                                            { options: FilmShot::SETTINGS } ])
    attributes[:options] = @shot.options.merge(attributes[:options].to_h) if attributes.key?(:options)
    attributes[:start_source] = attributes[:start_source].presence if attributes.key?(:start_source)
    attributes[:character_id] = attributes[:character_id].presence if attributes.key?(:character_id)
    # A picture from My media (Image studio): the shot starts from that file; nothing is copied.
    if (creation_id = attributes.delete(:start_creation_id))
      attributes[:start_image] = current_user.creations.ready.where(kind: "image").joins(:file_attachment).find(creation_id).file.blob
    end
    attributes[:start_source] = "image" if attributes[:start_image].present?
    if attributes.key?(:take_id) && @shot.takes.ready.none? { |take| take.id == attributes[:take_id].to_i }
      return redirect_to(film_path(@film), alert: "That take isn't ready.")
    end

    saved = @shot.update(attributes)
    respond_to do |format|
      # The description saves itself as it's typed (film-autosave).
      format.json { saved ? head(:no_content) : render(json: { errors: @shot.errors.full_messages }, status: :unprocessable_entity) }
      format.html do
        if saved
          redirect_to film_path(@film, shot: @shot.id)
        else
          redirect_to film_path(@film, shot: @shot.id), alert: @shot.errors.full_messages.to_sentence
        end
      end
    end
  end

  def destroy
    return redirect_to(film_path(@film), alert: "A film needs at least one shot.") if @film.shots.one?

    @shot.destroy!
    redirect_to film_path(@film)
  end

  # The filmstrip's drag and drop: the shots' ids in their new order.
  def reorder
    @film.reorder!(Array(params[:ids]))
    respond_to do |format|
      format.json { head :no_content }
      format.html { redirect_to film_path(@film, shot: params[:shot]) }
    end
  end

  def move
    @shot.move!(params[:step].to_i.clamp(-1, 1))
    redirect_to film_path(@film, shot: @shot.id)
  end

  # Generate on the start frame: an AI picture of the description (credits per AI image).
  def keyframe
    return redirect_to(film_path(@film, shot: @shot.id), alert: "Describe shot #{@shot.number} first.") if @shot.prompt.blank?

    @shot.generate_keyframe!
    redirect_to film_path(@film, shot: @shot.id), notice: "Making the start picture. #{helpers.pluralize(CreditPricing.ai_image, "credit")} charged."
  rescue User::InsufficientCredits
    redirect_to film_path(@film, shot: @shot.id), alert: "You don't have enough credits for this. You have #{current_user.reload.credits_balance}."
  end

  # Test clip (draft=1: the cheapest engine at 480p) or final take (the shot's engine at its quality).
  def take
    draft = params[:draft] == "1"
    return redirect_to(film_path(@film, shot: @shot.id), alert: "Describe shot #{@shot.number} first.") if @shot.prompt.blank?
    if @shot.waiting_on_previous?
      return redirect_to(film_path(@film, shot: @shot.id),
                         alert: "Shot #{@shot.number} starts where shot #{@shot.number - 1} ends: make a take of shot #{@shot.number - 1} first.")
    end

    attributes = @shot.take_attributes(draft: draft)
    creation = Creation.start!(current_user, attributes)
    if creation.persisted?
      redirect_to film_path(@film, shot: @shot.id),
                  notice: "Making a #{draft ? "test clip" : "final take"} of shot #{@shot.number}. #{helpers.pluralize(creation.credits_charged, "credit")} charged."
    else
      discard_last_frame(attributes)
      redirect_to film_path(@film, shot: @shot.id), alert: creation.errors.full_messages.to_sentence
    end
  rescue User::InsufficientCredits
    discard_last_frame(attributes)
    redirect_to film_path(@film, shot: @shot.id), alert: "You don't have enough credits for this. You have #{current_user.reload.credits_balance}."
  end

  private
    # The still cut from the shot before for a take that didn't start: nothing else uses it.
    def discard_last_frame(attributes)
      blob = attributes&.dig(:input_image)
      blob.purge_later if @shot.starts_from_previous? && blob.is_a?(ActiveStorage::Blob) && blob.attachments.none?
    end

    def set_film
      @film = current_user.films.find(params[:film_id])
    end

    def set_shot
      @shot = @film.shots.find(params[:id])
    end
end
