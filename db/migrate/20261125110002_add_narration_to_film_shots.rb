class AddNarrationToFilmShots < ActiveRecord::Migration[8.1]
  # What the voice says over a film shot (optional); the scene (prompt) is what the camera shows.
  def change
    add_column :film_shots, :narration, :text, default: "", null: false
  end
end
