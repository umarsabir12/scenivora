class AddAdminToUsers < ActiveRecord::Migration[8.1]
  # An admin signs in like anyone else and also gets the Admin dashboard (/admin).
  def change
    add_column :users, :admin, :boolean, default: false, null: false
  end
end
