namespace :users do
  desc "Make a user, or give an existing one a new random password: bin/rails \"users:password[email@example.com]\""
  task :password, %i[email] => :environment do |_task, args|
    password = SecureRandom.base58(20)
    user = User.find_or_initialize_by(email: args.fetch(:email).strip.downcase)
    created = user.new_record?

    user.update!(password: password)
    puts "#{created ? "Created" : "New password for"} #{user.email}. Password (shown once): #{password}"
  end
end
