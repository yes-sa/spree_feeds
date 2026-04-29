module SpreeFeeds
  class Engine < Rails::Engine
    require 'spree/core'
    isolate_namespace Spree
    engine_name 'spree_feeds'

    config.generators do |g|
      g.test_framework :rspec
    end

    initializer 'spree_feeds.environment', before: :load_config_initializers do |_app|
      SpreeFeeds::Config = SpreeFeeds::Configuration.new
    end

    initializer 'spree_feeds.assets' do |app|
      if app.config.respond_to?(:assets)
        app.config.assets.paths << root.join('app/javascript')
        app.config.assets.precompile += %w[spree_feeds_manifest]
      end
    end

    initializer 'spree_feeds.importmap', before: 'importmap' do |app|
      if app.config.respond_to?(:importmap)
        app.config.importmap.paths << root.join('config/importmap.rb')
        # https://github.com/rails/importmap-rails?tab=readme-ov-file#sweeping-the-cache-in-development-and-test
        app.config.importmap.cache_sweepers << root.join('app/javascript')
      end
    end
  end
end
