namespace :admin do
  desc "Make an admin (they sign in at /admin/sign_in) with a random password: bin/rails \"admin:create[admin@example.com]\""
  task :create, %i[email] => :environment do |_task, args|
    password = SecureRandom.base58(20)
    admin = Admin.find_or_initialize_by(email: args.fetch(:email).strip.downcase)
    abort "#{admin.email} is already an admin." if admin.persisted?

    admin.update!(password: password)
    puts "Created admin #{admin.email}. Password (shown once): #{password}"
  end
end
