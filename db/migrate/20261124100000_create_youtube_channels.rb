# YouTube channels a user connected through Google sign-in. One Google login can reach several
# channels (a person's own and brand channels), so each row holds a copy of the login that reached it.
class CreateYoutubeChannels < ActiveRecord::Migration[8.1]
  def change
    create_table :youtube_channels do |t|
      t.references :user, null: false, foreign_key: true
      t.string :channel_id, null: false
      t.string :title, null: false
      t.string :thumbnail_url
      t.text :refresh_token, null: false
      t.string :scopes, null: false, default: ""
      t.timestamps
    end
    add_index :youtube_channels, [ :user_id, :channel_id ], unique: true
  end
end
