pin 'application-spree-feeds', to: 'spree_feeds/application.js', preload: false

pin_all_from SpreeFeeds::Engine.root.join('app/javascript/spree_feeds/controllers'),
             under: 'spree_feeds/controllers',
             to:    'spree_feeds/controllers',
             preload: 'application-spree-feeds'
