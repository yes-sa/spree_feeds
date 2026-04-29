module FeedRakeHelper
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
    case feed
    when 'meta'
      "SpreeFeeds::Feed::#{app_namespace}::MetaService".constantize.new(store, locale).call
    when 'luigi'
      "SpreeFeeds::Feed::#{app_namespace}::LuigiService".constantize.new(store, locale).call
    when 'synerise'
      "SpreeFeeds::Feed::#{app_namespace}::SyneriseService".constantize.new(store, locale).call
    when 'trustmate'
      "SpreeFeeds::Feed::#{app_namespace}::TrustmateService".constantize.new(store, locale).call
    else
      raise _('Unknown feed type')
    end
  rescue NameError => e
    raise NotImplementedError, "Not implemented feed type: #{feed}, for this application: #{app_namespace}"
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

  def app_namespace
    case Rails.application.class.module_parent.name
    when 'Verona'
      'VeronaPl'
    when 'YesSpree'
      'YesJewellery'
    else raise _('Unknown application')
    end
  end
end