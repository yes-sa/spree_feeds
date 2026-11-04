require 'countries'

module SpreeFeeds
  module Feed
    module VeronaPl
      # Spree 5.x based feeds
      class BaseGenerateService
        INVALID_PROPERTY_PREFIXES = [
          'No finishe', 'Bez wykońc', 'Žádné doko', '{:stone=>"', 'BRAK'
        ].freeze

        XML_KEY_MAP = {
          'simple_type' => 'g:product_type',
          'ores' => 'g:metal',
          'ore_color' => 'g:metal',
          'milessimal_fineness' => 'c:fineness',
          'possible_engraver' => 'c:engraver',
          'days_completion_time' => 'c:completion_days',
          'stone' => 'g:stone',
          'style' => 'g:style',
          'themes' => 'g:themes'
        }.freeze

        # Product data that used to live in +public_metadata+ and is a metafield
        # since Verona moved off that column (deprecated in Spree 5.6). Reads
        # still fall back to the legacy column, so this works whether or not the
        # host application has run its backfill yet.
        #
        # Keys are duplicated here rather than taken from the application --
        # this gem also serves YesJewellery, which stays on public_metadata.
        PIM_NAMESPACE = 'pim'
        IMAGES_KEY = 'images'
        VARIANT_NAMESPACE = 'variant'
        COMPLETION_TIME_KEY = 'days_completion_time'

        # Which metafields to batch-load per product batch, by resource type.
        FEED_METAFIELDS = {
          'Spree::Product' => [[PIM_NAMESPACE, IMAGES_KEY]],
          'Spree::Variant' => [[PIM_NAMESPACE, IMAGES_KEY], [VARIANT_NAMESPACE, COMPLETION_TIME_KEY]]
        }.freeze

        def initialize(store, locale)
          @store = store
          @locale = locale
        end

        def call
          puts "Generating feed for #{@store.code} (#{@locale})"

          progress_bar = new_bar
          xml = new_xml
          xml.instruct! :xml, version: '1.0'
          xml.rss('xmlns:g' => 'http://base.google.com/ns/1.0', 'xmlns:c' => 'http://base.google.com/cns/1.0', :version => '2.0') do
            xml.channel do
              xml.title(@store.name)
              xml.link(@store.storefront_url)
              xml.description(translate_description(@locale))
              xml.language(@locale.downcase)
              @store.products.active.in_batches(of: 1000).each do |product_batch|
                @metafields_with_keys = fetch_metafield_properties(product_batch)
                @feed_metafields = fetch_feed_metafields(product_batch)
                @image_overrides = {}
                product_batch.each do |product|
                  xml << build_xml(product)
                  progress_bar.increment
                end
              end
            end
            progress_bar.finish
          end
        end

        private

        def additional_categories(xml, product)
          product.taxons.pluck(:pretty_name).each do |pretty_name|
            next if pretty_name.blank?

            xml.tag!('g:additional_product_type', pretty_name)
          end
        end

        def build_xml(product)
          @locale ||= @store.default_locale
          currency = effective_currency
          xml_builder = new_xml

          return xml_builder.target! unless product.active? && product.price_in(currency).amount?

          product_body(product, currency, xml_builder)
          xml_builder.target!
        end

        def product_body(product, currency, xml_builder)
          raise NotImplementedError
        end

        def multi_value_properties
          raise NotImplementedError
        end

        def valid_property_names
          raise NotImplementedError
        end

        def default_mapping
          XML_KEY_MAP
        end

        def new_xml
          Builder::XmlMarkup.new
        end

        def new_bar
          ProgressBar.create(
            total: @store.products.active.count,
            format: '%a %e %P% Processed: %c from %C'
          )
        end

        def translate_description(locale)
          {
            en: 'Find out about new products first! Always be in the know when new products become available',
            sk: 'Najprv sa informujte o nových produktoch! Vždy buďte informovaní, keď budú k dispozícii nové produkty',
            cs: 'Nejprve se informujte o nových produktech! Buďte vždy informováni, když budou k dispozici nové produkty',
            pl: 'bajojajo'
          }[locale.to_sym]
        end

        def effective_currency
          return 'EUR' if @locale == 'en'
          return 'PLN' if @locale == 'pl'
          # For backward compatibility with new store codes, e.g.:
          # from cz.yesjewellery.com to YES-ON-DETAL-CZ
          country_code = @store.code.include?('.') ? @store.code.split('.').first : @store.code.split('-').last.downcase
          country = ISO3166::Country[country_code]
          country&.currency&.iso_code
        end

        def product_has_variants?(product, currency)
          product.variants_and_option_values(currency).any?
        end

        def price_tags_xml(xml, price_obj, product, currency)
          if obj_on_sale(product, price_obj)
            regular_price = "#{price_obj.compare_at_price} #{currency}"
            omnibus_price = price_obj.variant&.public_metadata&.fetch("omnibus_directive_price", nil)
            xml.tag!('g:price', regular_price)
            xml.tag!('g:sale_price', "#{price_obj.amount} #{currency}")
            # TODO: EK-433 https://yesbizuteria.atlassian.net/browse/EK-433
            xml.tag!('g:omnibus_price', "#{omnibus_price} #{currency}")
          else
            xml.tag!('g:price', "#{price_obj.amount} #{currency}")
          end
        end

        # We display all sale objects unless we want to whitelist only products
        # with taxons defined in ENV['PROMOTIONS_TAXON_IDS']
        def obj_on_sale(product, price_obj)
          if promotion_ids.present?
            defined?(price_obj.compare_at_price) && price_obj.compare_at_price.present? &&
              product.taxons.where(id: promotion_ids).any?
          else
            defined?(price_obj.compare_at_price) && price_obj.compare_at_price.present?
          end
        end

        def variant_options(variant)
          Spree::Variants::XmlFeedOptionsPresenter.new(variant).xml_options
        end

        # @param
        # obj [Spree::Product, Spree::Variant]
        # currency ['EUR', 'CZK']
        def eligible_price?(obj, currency)
          obj.price_in(currency).amount&.positive?
        end

        def metafields_xml(xml, product)
          @metafields_with_keys[product.id]&.each do |prod_prop|
            key   = prod_prop[:key]
            value = prod_prop[:value]
            next if invalid_property?(value, key)

            xml_key = default_mapping.fetch(key, "c:#{key}")

            if multi_value_properties.include?(key) && value.include?(',')
              value.split(',').map(&:strip).each do |individual_value|
                xml.tag!(xml_key, individual_value.capitalize)
              end
            else
              xml.tag!(xml_key, value.capitalize)
            end
          end
        end

        def public_metadata_xml(xml, product)
          product.public_metadata&.each do |key, value|
            next if invalid_property?(value, key)

            xml_key = default_mapping.fetch(key, "c:#{key}")

            if multi_value_properties.include?(key) && value.include?(',')
              value.split(',').map(&:strip).each do |individual_value|
                next if individual_value.blank?

                xml.tag!(xml_key, individual_value.capitalize)
              end
            elsif multi_value_properties.include?(key)
              value.each do |individual_value|
                if individual_value.is_a?(Hash)
                  individual_value.each do |k, v|
                    next if v.blank?
                    xml_key = default_mapping.fetch(k, "c:#{k}")

                    xml.tag!(xml_key, v.capitalize)
                  end
                else
                  next if individual_value.blank?

                  xml.tag!(xml_key, individual_value.capitalize)
                end
              end
            else
              next if value.is_a?(Array) || value.blank?

              xml.tag!(xml_key, value.capitalize)
            end
          end
        end

        def variants_to_feed(all_variants)
          unique_variants = all_variants.uniq(&:sku)
          variants_with_images(unique_variants, all_variants)
        end

        def variants_with_images(unique_variants, all_variants)
          unique_variants.map do |variant|
            preferred_variant = find_preferred_variant(all_variants, variant)
            ensure_image_attached(preferred_variant, unique_variants)
            preferred_variant
          end
        end

        def find_preferred_variant(all_variants, variant)
          all_variants.find { |x| x.sku == variant.sku && x.in_stock? } || variant
        end

        # Borrows an image from a sibling variant for the length of this run.
        # Kept in +@image_overrides+ instead of mutated onto the record, so a
        # feed run never writes to the variant it is only reading.
        def ensure_image_attached(variant, fallback_pool)
          return if image_present?(variant)

          fallback_image = find_any_image(fallback_pool)
          return unless fallback_image

          @image_overrides ||= {}
          @image_overrides[resource_key(variant)] = [fallback_image]
        end

        def image_present?(variant)
          images_for(variant).dig(0, 'url').present?
        end

        def find_any_image(variants)
          variants.each do |v|
            image = images_for(v).first
            return image if image&.dig('url')
          end
          nil
        end

        def fetch_metafield_properties(products)
          product_ids = products.map(&:id)
          metafields = metafield_attributes(product_ids)
          tags = tag_attributes(product_ids)

          metafields.merge(tags) do |_product_id, metafield_values, tag_values|
            metafield_values + tag_values
          end
        end

        def metafield_attributes(product_ids)
          ::Spree::Metafield
            .where(resource_id: product_ids)
            .joins(:metafield_definition)
            .pluck(
              'spree_metafields.resource_id',
              'spree_metafield_definitions.key',
              'spree_metafields.value'
            )
            .group_by(&:first)
            .transform_values do |entries|
              entries.map { |(_, key, value)| { key: key, value: value.to_s } }
            end
        end

        def tag_attributes(product_ids)
          tag_rows = ActsAsTaggableOn::Tagging
                     .where(taggable_id: product_ids)
                     .joins(:tag)
                     .pluck('spree_taggings.taggable_id', 'spree_tags.name')

          tag_rows.group_by(&:first).transform_values do |entries|
            entries.filter_map do |(_, tag_name)|
              key, separator, value = tag_name.partition('/')
              next if separator.blank? || key.blank? || value.blank?

              value = ActiveModel::Type::Boolean.new.cast(value) ? 1 : 0 if %w[true false].include?(value.downcase)
              { key: key, value: value.to_s }
            end
          end
        end

        def invalid_value?(value)
          if value.is_a?(Hash)
            value.values.reject do |v|
              INVALID_PROPERTY_PREFIXES.any? { |prefix| v.start_with?(prefix) }
            end
          else
            INVALID_PROPERTY_PREFIXES.any? { |prefix| value.start_with?(prefix) }
          end
        end

        def invalid_property?(value, key)
          return true if value.blank? || value == 'nil' || valid_property_names.exclude?(key)

          case value.class.name
          when 'String'
            return true if invalid_value?(value)
          when 'Array'
            return true unless value.reject{ |v| invalid_value?(v)}.empty?
          when 'Hash'
            return true if value.values.reject{ |v| invalid_value?(v)}.empty?
          end

          false
        end

        def promotion_ids
          @promotion_ids ||= ENV['PROMOTIONS_TAXON_IDS']&.split(',')&.map(&:to_i)
        end

        # @param
        # obj [Spree::Product, Spree::Variant]
        # index [Integer]
        def image_url(obj, index)
          images_for(obj)[index]&.dig('url')
        end

        # The PIM gtin lands on the +barcode+ column (ProductsWorker), so this
        # never had anything to read from public_metadata.
        #
        # @param
        # obj [Spree::Product, Spree::Variant]
        def gtin(obj)
          obj.barcode
        end

        # @param
        # obj [Spree::Product, Spree::Variant]
        # @return [Array<Hash>] image entries in their original order, so the
        #   nth entry keeps feeding the nth +g:image_link+
        def images_for(obj)
          key = resource_key(obj)
          return @image_overrides[key] if @image_overrides&.key?(key)

          parse_images(feed_metafield(obj, PIM_NAMESPACE, IMAGES_KEY)) || legacy_images(obj)
        end

        def completion_time(obj)
          feed_metafield(obj, VARIANT_NAMESPACE, COMPLETION_TIME_KEY).presence ||
            legacy_public_metadata(obj)[COMPLETION_TIME_KEY]
        end

        # Reads the value batch-loaded for the current product batch. A loaded
        # batch is trusted even when it holds nothing for this record, so a feed
        # run costs no query per product or variant.
        def feed_metafield(obj, namespace, key)
          if @feed_metafields
            return @feed_metafields.dig(resource_key(obj), "#{namespace}.#{key}")
          end

          ::Spree::Metafield
            .joins(:metafield_definition)
            .where(resource_type: resource_key(obj).first, resource_id: obj.id)
            .find_by(spree_metafield_definitions: { namespace: namespace, key: key })
            &.value
        end

        def fetch_feed_metafields(products)
          product_ids = products.map(&:id)
          variant_ids = ::Spree::Variant.where(product_id: product_ids).pluck(:id)

          FEED_METAFIELDS.each_with_object({}) do |(resource_type, pairs), map|
            ids = resource_type == 'Spree::Product' ? product_ids : variant_ids
            next if ids.empty?

            metafield_rows(resource_type, ids, pairs).each do |resource_id, namespace, key, value|
              (map[[resource_type, resource_id]] ||= {})["#{namespace}.#{key}"] = value
            end
          end
        end

        def metafield_rows(resource_type, ids, pairs)
          ::Spree::Metafield
            .joins(:metafield_definition)
            .where(resource_type: resource_type, resource_id: ids)
            .where(
              spree_metafield_definitions: {
                namespace: pairs.map(&:first).uniq, key: pairs.map(&:last).uniq
              }
            )
            .pluck(
              'spree_metafields.resource_id',
              'spree_metafield_definitions.namespace',
              'spree_metafield_definitions.key',
              'spree_metafields.value'
            )
        end

        # @return [Array<Hash>, nil] nil when there is no metafield to read, so
        #   the caller can fall back to the legacy column
        def parse_images(raw)
          return if raw.blank?

          parsed = raw.is_a?(String) ? JSON.parse(raw) : raw
          Array.wrap(parsed).select { |image| image.is_a?(Hash) }
        rescue JSON::ParserError
          nil
        end

        # Legacy source: +public_metadata+, deprecated in Spree 5.6. Drop both
        # helpers once every host application has run its backfill.
        def legacy_images(obj)
          Array.wrap(legacy_public_metadata(obj)['images']).select { |image| image.is_a?(Hash) }
        end

        def legacy_public_metadata(obj)
          return {} unless obj.respond_to?(:public_metadata)

          metadata = obj.public_metadata
          metadata.is_a?(Hash) ? metadata : {}
        end

        def resource_key(obj)
          klass = obj.class
          klass = klass.base_class if klass.respond_to?(:base_class)

          [klass.name, obj.id]
        end

        def wrap_cdata(value)
          return if value.blank?

          "<![CDATA[ #{value} ]]>"
        end
      end
    end
  end
end
