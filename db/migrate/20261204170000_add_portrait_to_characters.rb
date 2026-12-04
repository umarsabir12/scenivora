# A character drawn on the Characters page: the Image studio creation that makes its portrait. Its
# picture is copied in when that creation is ready.
class AddPortraitToCharacters < ActiveRecord::Migration[8.1]
  def change
    add_reference :characters, :portrait, foreign_key: { to_table: :creations, on_delete: :nullify }
  end
end
