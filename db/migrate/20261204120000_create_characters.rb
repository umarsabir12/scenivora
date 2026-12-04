# Image studio's characters: a named picture of a person the user keeps, sent along with a prompt so
# the engine draws the same face and clothes in a new scene. An image remembers the character it used.
class CreateCharacters < ActiveRecord::Migration[8.1]
  def change
    create_table :characters do |t|
      t.references :user, null: false, foreign_key: true
      t.string :name, null: false
      t.timestamps
    end
    add_reference :creations, :character, foreign_key: { on_delete: :nullify }
  end
end
