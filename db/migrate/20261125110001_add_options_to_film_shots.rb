class AddOptionsToFilmShots < ActiveRecord::Migration[8.1]
  # Look, quality and sound move from the film to each shot (the film keeps its title and shape).
  # Existing shots take their film's settings and engine, so nothing they make changes.
  def up
    add_column :film_shots, :options, :jsonb, default: {}, null: false
    execute <<~SQL
      UPDATE film_shots SET
        options = jsonb_strip_nulls(jsonb_build_object('style', films.options->'style', 'resolution', films.options->'resolution', 'sound', films.options->'sound')),
        model_key = COALESCE(film_shots.model_key, films.model_key)
      FROM films WHERE films.id = film_shots.film_id
    SQL
  end

  def down
    remove_column :film_shots, :options
  end
end
