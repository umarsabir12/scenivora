# A cost made for a user outside any project or creation, such as AI Enhance on Create video.
class AddUserToApiUsages < ActiveRecord::Migration[8.1]
  def change
    add_reference :api_usages, :user, foreign_key: true
  end
end
