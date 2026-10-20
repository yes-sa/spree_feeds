# Spree Feeds

This is a Feeds extension for [Spree Commerce](https://spreecommerce.org), an open source e-commerce platform built with Ruby on Rails.

## Installation

1. Add this extension to your Gemfile with this line:

    ```ruby
    bundle add spree_feeds
    ```

2. Run the install generator

    ```ruby
    bundle exec rails g spree_feeds:install
    ```

3. Restart your server

  If your server was running, restart it so that it can find the assets properly.

## Required environment variables
FRONT_URL: '', and:
### if aws is used:
S3_PRODUCT_FEED_BUCKET: ''\
S3_PRODUCT_FEED_AWS_REGION: ''\
S3_PRODUCT_FEED_AWS_ACCESS_KEY_ID: ''\
S3_PRODUCT_FEED_AWS_SECRET_KEY: ''\
### if cloudflare is used:
R2_BUCKET: ''\
R2_ENDPOINT: ''\
R2_SECRECT_ACCESS_KEY: ''\
R2_ACCESS_KEY_ID: ''\
R2_REGION: ''

## Developing

1. Create a dummy app

    ```bash
    bundle update
    bundle exec rake test_app
    ```

2. Add your new code
3. Run tests

    ```bash
    bundle exec rspec
    ```

When testing your applications integration with this extension you may use it's factories.
Simply add this require statement to your spec_helper:

```ruby
require 'spree_feeds/factories'
```

## Adding new feed type
1. Simply create new task in lib/tasks/feed_generator.rake with name of service the feed is created for.

## Adding feed for a new application

1. Add your name app in FeedRakeHelper.app_namespace
2. Create unique directory inside app/services/feeds/feeds_services for your app
3. Add base_generate_service file as a base (you can copy-paste from other ones and customize if needed). 
#### Caution! If you copy-paste: feeds for different applications are configured for their current Spree version – make sure it fits your app's Spree version (e.g. Spree 5.x uses metafields for product properties unlike Spree 4.x)
4. Add your feed service to the created directory, properly named and inheriting from your BaseGenerateService

## Adding new feed for existing application within existing feed types (check lib/tasks/feed_generator.rake)
1. Create in the proper namespace your new service and customize it as needed. Everything else is already set up.

## Releasing a new version

```shell
bundle exec gem bump -p -t
bundle exec gem release
```

For more options please see [gem-release README](https://github.com/svenfuchs/gem-release)

## Contributing

If you'd like to contribute, please take a look at the
[instructions](CONTRIBUTING.md) for installing dependencies and crafting a good
pull request.
