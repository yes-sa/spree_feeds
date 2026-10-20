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

        def ensure_image_attached(variant, fallback_pool)
          return if image_present?(variant)

          fallback_image = find_any_image(fallback_pool)
          return unless fallback_image

          variant.public_metadata['images'] ||= []
          variant.public_metadata['images'] << fallback_image
        end

        def image_present?(variant)
          variant.public_metadata&.dig('images', 0, 'url')
        end

        def find_any_image(variants)
          variants.each do |v|
            image = v.public_metadata&.dig('images', 0)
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
          obj.public_metadata&.fetch('images', nil)&.fetch(index, nil)&.fetch('url', nil)
        end

        # @param
        # obj [Spree::Product, Spree::Variant]
        def gtin(obj)
          obj.public_metadata.fetch('gtin', nil)
        end

        def wrap_cdata(value)
          return if value.blank?

          "<![CDATA[ #{value} ]]>"
        end
      end
    end
  end
end
