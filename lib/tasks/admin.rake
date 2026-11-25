namespace :admin do
  desc "Make a user an admin, creating them with a random password if new: bin/rails \"admin:create[admin@example.com]\""
  task :create, %i[email] => :environment do |_task, args|
    email = args.fetch(:email)
    user = User.find_or_initialize_by(email: email.strip.downcase)
    password = SecureRandom.base58(20) if user.new_record?
    user.password = password if password
    user.admin = true
    user.save!

    if password
      puts "Created admin #{user.email}. Password (shown once; change it after signing in): #{password}"
    else
      puts "#{user.email} is now an admin. Their password is unchanged."
    end
  end
end
