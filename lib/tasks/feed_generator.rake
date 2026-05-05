require 'faraday'
require 'aws-sdk-s3'
require 'feed_rake_helper'
namespace :products do
  self.include FeedRakeHelper
  namespace :feed do
    desc 'Generate products feed for luigibox and send to S3'
    task :luigi, %i[store upload] => :environment do |_t, args|
      args.with_defaults(store: nil, upload: !Rails.env.development?)
      upload = cast_boolean(args[:upload])
      feed_name = 'luigi'
      stores(args).each do |store|
        store.supported_locales_list.map(&:downcase).each do |locale|
          I18n.with_locale(locale) do
            filepath = filepath(store, locale, feed_name)
            xml = generate_new_feed(store, locale, feed_name)
            create_tmp_feed_file(xml, feed_name, filepath)
            upload ? upload_file_to_bucket(filepath) : Rails.logger.debug("Upload set to #{args[:upload]}, skipping")
          end
        end
      end
    end

    desc 'Generate products feed for meta and send to S3'
    task :meta, %i[store upload] => :environment do |_t, args|
      args.with_defaults(store: nil, upload: !Rails.env.development?)
      upload = cast_boolean(args[:upload])
      feed_name = 'meta'
      stores(args).each do |store|
        store.supported_locales_list.map(&:downcase).each do |locale|
          I18n.with_locale(locale) do
            filepath = filepath(store, locale, feed_name)
            xml = generate_new_feed(store, locale, feed_name)
            create_tmp_feed_file(xml, feed_name, filepath)
            upload ? upload_file_to_bucket(filepath) : Rails.logger.debug("Upload set to #{args[:upload]}, skipping")
          end
        end
      end
    end

    desc 'Generate products feed for synerise and send to S3'
    task :synerise, %i[store upload] => :environment do |_t, args|
      args.with_defaults(store: nil, upload: !Rails.env.development?)
      upload = cast_boolean(args[:upload])
      feed_name = 'synerise'
      stores(args).each do |store|
        store.supported_locales_list.map(&:downcase).each do |locale|
          I18n.with_locale(locale) do
            filepath = filepath(store, locale, feed_name)
            xml = generate_new_feed(store, locale, feed_name)
            create_tmp_feed_file(xml, feed_name, filepath)
            upload ? upload_file_to_bucket(filepath) : Rails.logger.debug("Upload set to #{args[:upload]}, skipping")
          end
        end
      end
    end

    desc 'Generate products feed for trustmate and send to S3'
    task :trustmate, %i[store upload] => :environment do |_t, args|
      args.with_defaults(store: nil, upload: !Rails.env.development?)
      upload = cast_boolean(args[:upload])
      feed_name = 'trustmate'
      stores(args).each do |store|
        store.supported_locales_list.map(&:downcase).each do |locale|
          I18n.with_locale(locale) do
            filepath = filepath(store, locale, feed_name)
            xml = generate_new_feed(store, locale, feed_name)
            create_tmp_feed_file(xml, feed_name, filepath)
            upload ? upload_file_to_bucket(filepath) : Rails.logger.debug("Upload set to #{args[:upload]}, skipping")
          end
        end
      end
    end
  end
end
