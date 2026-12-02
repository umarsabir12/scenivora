# The credits charged for a scene's AI image while it is being made, so whoever ends the "generating"
# state (the image job, or deleting the scene) can give them back exactly once.
class AddAiCreditsToScenes < ActiveRecord::Migration[8.1]
  def change
    add_column :scenes, :ai_credits, :integer, default: 0, null: false
  end
end
