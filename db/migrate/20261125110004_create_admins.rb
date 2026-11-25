class CreateAdmins < ActiveRecord::Migration[8.1]
  # The people who run Scenivora: their own accounts and login (/admin/sign_in), separate from users.
  # They replace the admin switch on users.
  def change
    create_table :admins do |t|
      t.string :email, null: false
      t.string :encrypted_password, null: false
      t.datetime :remember_created_at
      t.timestamps
    end
    add_index :admins, :email, unique: true

    remove_column :users, :admin, :boolean, default: false, null: false
  end
end
