# Starter cast characters (config/starter_characters.yml) have no draft behind them, so a character
# keeps its own description and look, and remembers which starter it was added from.
class AddStarterFieldsToCharacters < ActiveRecord::Migration[8.1]
  def change
    add_column :characters, :description, :text
    add_column :characters, :style, :string
    add_column :characters, :starter_key, :string
  end
end
