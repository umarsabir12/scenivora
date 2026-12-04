# The Characters page (Create > Characters): the people Image studio can keep the same. A character is
# drawn from a description (charged as an image on the engine that takes characters), uploaded, or
# saved from one of the user's images ("Save as character" in Image studio's viewer). Removing one
# keeps the images made with it.
class CharactersController < ApplicationController
  def index
    @characters = current_user.characters.recent.includes(:portrait).with_attached_picture
    @model = CreationModels.with_references.first
  end

  def create
    character =
      if params[:description]
        Character.draw!(current_user, name: params[:name], description: params[:description], style: params[:style])
      elsif params[:creation_id].present?
        Character.from_creation(current_user, current_user.creations.find_by(id: params[:creation_id], kind: "image"), name: params[:name])
      else
        current_user.characters.build(name: params[:name], picture: params[:picture])
      end
    character.save if character.new_record? && character.errors.empty?

    if character.persisted?
      notice = character.drawing? ? "Drawing #{character.name}. It takes about 10 seconds." : "#{character.name} is saved."
      redirect_to characters_path, notice: notice
    else
      redirect_to characters_path, alert: character.errors.full_messages.to_sentence
    end
  rescue User::InsufficientCredits
    redirect_to characters_path, alert: "You don't have enough credits for this. You have #{current_user.reload.credits_balance}."
  end

  # Draws a character whose portrait failed again, from the same description, and drops the failed one.
  def retry
    failed = current_user.characters.find(params[:id])
    return redirect_to(characters_path) unless failed.failed?

    character = Character.draw!(current_user, name: failed.name, description: failed.description, style: failed.portrait.style)
    if character.persisted?
      failed.destroy!
      redirect_to characters_path, notice: "Drawing #{character.name} again."
    else
      redirect_to characters_path, alert: character.errors.full_messages.to_sentence
    end
  rescue User::InsufficientCredits
    redirect_to characters_path, alert: "You don't have enough credits for this. You have #{current_user.reload.credits_balance}."
  end

  def destroy
    character = current_user.characters.find(params[:id])
    character.destroy!
    redirect_to characters_path, notice: "#{character.name} is removed. Images made with them stay."
  end
end
