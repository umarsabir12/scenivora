# A film shot's own engine (nil: the film's), and where its takes start from: "image" (a picture
# the user uploaded or generated, attached as start_image), "previous" (the last frame of the shot
# before) or nil (the description alone). Replaces the continues switch.
class AddStartFramesToFilmShots < ActiveRecord::Migration[8.1]
  def up
    add_column :film_shots, :model_key, :string
    add_column :film_shots, :start_source, :string
    add_column :film_shots, :keyframe_status, :string
    add_column :film_shots, :keyframe_error, :string
    execute "UPDATE film_shots SET start_source = 'previous' WHERE continues"
    remove_column :film_shots, :continues
  end

  def down
    add_column :film_shots, :continues, :boolean, null: false, default: false
    execute "UPDATE film_shots SET continues = TRUE WHERE start_source = 'previous'"
    remove_column :film_shots, :keyframe_error
    remove_column :film_shots, :keyframe_status
    remove_column :film_shots, :start_source
    remove_column :film_shots, :model_key
  end
end
