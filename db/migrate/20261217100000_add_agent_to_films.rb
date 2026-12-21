# Film Agent: the brief a film was planned from, and the agent's settings and progress (nil on a
# film directed by hand).
class AddAgentToFilms < ActiveRecord::Migration[8.1]
  def change
    add_column :films, :brief, :text
    add_column :films, :agent, :jsonb
  end
end
