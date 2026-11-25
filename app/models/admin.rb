# Someone who runs Scenivora. Admins sign in at /admin/sign_in, apart from users, and only see the
# Admin dashboard. There's no sign-up: `bin/rails "admin:create[email]"` makes one.
class Admin < ApplicationRecord
  devise :database_authenticatable, :rememberable, :validatable

  normalizes :email, with: ->(email) { email.strip.downcase }
end
