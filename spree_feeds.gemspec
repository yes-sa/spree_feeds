# encoding: UTF-8
lib = File.expand_path('../lib/', __FILE__)
$LOAD_PATH.unshift lib unless $LOAD_PATH.include?(lib)

require 'spree_feeds/version'

Gem::Specification.new do |s|
  s.platform    = Gem::Platform::RUBY
  s.name        = 'spree_feeds'
  s.version     = SpreeFeeds::VERSION
  s.summary     = "Spree Commerce Feeds Extension"
  s.required_ruby_version = '>= 3.2'

  s.author    = 'Tomasz Strzeszewski'
  s.email     = 'tomasz.strzeszewski@yes.pl'
  s.homepage  = 'https://github.com/spree_feeds'
  s.license   = 'MIT'

  s.files        = Dir["{app,config,db,lib,vendor}/**/*", "LICENSE.md", "Rakefile", "README.md"].reject { |f| f.match(/^spec/) && !f.match(/^spec\/fixtures/) }
  s.require_path = 'lib'
  s.requirements << 'none'

  s.add_dependency 'spree'
  s.add_dependency 'rails', '>= 7.2'
  s.add_dependency 'ruby-progressbar'
  s.add_dependency 'aws-sdk-s3'
  s.add_dependency 'rspec-rails'
  s.add_development_dependency 'spree_dev_tools'
end
