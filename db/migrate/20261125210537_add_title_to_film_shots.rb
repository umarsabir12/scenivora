class AddTitleToFilmShots < ActiveRecord::Migration[8.1]
  # A shot's short name in the filmstrip ("Shield wall at the pass"); blank shows the scene's first words.
  def change
    add_column :film_shots, :title, :string
  end
end
