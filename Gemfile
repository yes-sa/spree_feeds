source 'https://rubygems.org'

gem 'rails-controller-testing'
gem 'spree'

gem 'spree_dev_tools', '>= 0.6.0.rc1'

if ENV['DB'] == 'mysql'
  gem 'mysql2'
elsif ENV['DB'] == 'postgres'
  gem 'pg'
else
  gem 'sqlite3'
end
gem 'builder'
gem 'factory_bot_rails', '~> 6.4', '>= 6.4.4'
gem 'faker', '~> 3.5', '>= 3.5.1'
gem 'ffaker', '~> 2.23'
gem 'propshaft'
gem 'ruby-progressbar'

gemspec
