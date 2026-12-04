# A film shot's character: its AI start picture is drawn with the character's pictures, so the same
# person appears across the film's shots.
class AddCharacterToFilmShots < ActiveRecord::Migration[8.1]
  def change
    add_reference :film_shots, :character, foreign_key: { on_delete: :nullify }
  end
end
