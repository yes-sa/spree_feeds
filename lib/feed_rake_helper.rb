module FeedRakeHelper
  # Applications for which feeds can be generated.
  def app_namespace
    case Rails.application.class.module_parent.name
    when 'Verona'
      'VeronaPl'
    when 'YesSpree'
      'YesJewellery'
    else
      raise _("Unknown application: #{Rails.application.class.module_parent.name}")
    end
  end

  def translate_description(locale)
    {
      en: 'Find out about new products first! Always be in the know when new products become available',
      sk: 'Najprv sa informujte o nových produktoch! Vždy buďte informovaní, keď budú k dispozícii nové produkty',
      cs: 'Nejprve se informujte o nových produktech! Buďte vždy informováni, když budou k dispozici nové produkty',
      pl: 'bajojajo'
    }[locale.to_sym]
  end

  def upload_file_to_bucket(filepath)
    SpreeFeeds::Feed::UploadFileService.new(filepath).call
  end

  def create_tmp_feed_file(xml, feed_name, filepath)
    SpreeFeeds::Feed::CreateFileService.new(xml, feed_name, filepath).call
  end

  def generate_new_feed(store, locale, feed)
    "SpreeFeeds::Feed::#{app_namespace}::#{feed.capitalize}Service".constantize.new(store, locale).call
  rescue NameError => e
    raise NotImplementedError, "Not implemented feed type: #{feed.capitalize}, for this application: #{app_namespace}"
  rescue StandardError => e
    raise StandardError, "Unknown error generating feed: #{e.message}. #{app_namespace}, #{feed.capitalize}"
  end

  def stores(args)
    args[:store] ? Spree::Store.where(code: args[:store]) : Spree::Store.all
  end

  def filepath(store, locale, feed_name)
    filename = "product_catalog_#{store.code.downcase}_#{locale}.xml"
    "#{feed_name}/#{filename}"
  end

  def cast_boolean(arg)
    ActiveModel::Type::Boolean.new.cast(arg)
  end
end