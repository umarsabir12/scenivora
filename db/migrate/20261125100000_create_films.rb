# Video studio's "Direct multiple clips": a film is an ordered list of shots that share one engine,
# look, shape and quality. Each shot's takes are ordinary video creations (charged and refunded the
# same way), and the chosen takes are joined into the film's file.
class CreateFilms < ActiveRecord::Migration[8.1]
  def change
    create_table :films do |t|
      t.references :user, null: false, foreign_key: true
      t.string :title, null: false
      t.string :model_key, null: false
      t.jsonb :options, null: false, default: {}
      t.string :status, null: false, default: "draft"
      t.string :error
      t.integer :duration_ms
      t.timestamps
    end

    create_table :film_shots do |t|
      t.references :film, null: false, foreign_key: true
      t.integer :position, null: false
      t.text :prompt, null: false, default: ""
      t.integer :duration, null: false
      # Starts from the last frame of the shot before, so the action carries on across the cut.
      t.boolean :continues, null: false, default: false
      t.references :take, foreign_key: { to_table: :creations, on_delete: :nullify }
      t.timestamps
    end

    add_reference :creations, :film_shot, foreign_key: { on_delete: :nullify }
  end
end
