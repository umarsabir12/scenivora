# Image studio's characters: "Save as character" on one of the user's images, "Add a character" from
# an uploaded picture, and Remove. Images already made with a character keep their files.
class CharactersController < ApplicationController
  def create
    character =
      if params[:creation_id].present?
        Character.from_creation(current_user, current_user.creations.find_by(id: params[:creation_id], kind: "image"), name: params[:name])
      else
        current_user.characters.build(name: params[:name], picture: params[:picture])
      end
    if character.save
      redirect_to creations_path("image", character: character.id, anchor: "creation_form"), notice: "#{character.name} is saved. Pick them in Character."
    else
      redirect_to creations_path("image"), alert: character.errors.full_messages.to_sentence
    end
  end

  def destroy
    character = current_user.characters.find(params[:id])
    character.destroy!
    redirect_to creations_path("image", anchor: "creation_form"), notice: "#{character.name} is removed. Images made with them stay."
  end
end
