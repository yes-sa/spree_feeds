require 'English'
require 'countries'

module SpreeFeeds
  module Feed
    module VeronaPl
      # Spree 5.x based feeds
      class BaseGenerateService
        # Values meaning "no data". Synerise indexes whatever we send, so the attribute is skipped
        # instead (case-insensitive). Prefixes catch variants like "Brak kolekcji" or "Bez wykończeń/brak danych".
        PLACEHOLDER_PREFIX_PATTERN = /\A(brak\b|bez wykończ|no finish|žádné doko|\{:stone=>)/
        PLACEHOLDER_VALUES = %w[n/a na null nil undefined none test xxx].freeze
        PUNCTUATION_ONLY_PATTERN = /\A[[:punct:][:space:]]*\z/

        # Attributes Synerise expects as plain "true"/"false" regardless of how they are stored
        # (metafield "False", tag "false", "0"/"1", JSON boolean).
        BOOLEAN_KEYS = %w[possible_engraver].freeze
        BOOLEAN_STRINGS = %w[true false].freeze

        # Subtypes come per product type (subtype_rings/wielokamieniowy, Subtype_earrings/...),
        # Synerise gets them all as one attribute, c:subcategory. Matched case-insensitively.
        SUBTYPE_KEY = 'subtype'.freeze
        SUBTYPE_KEY_PATTERN = /\Asubtype/i

        # Keys of a variant's own completion days (variant metafield or variant public metadata).
        VARIANT_COMPLETION_DAYS_KEYS = %w[days_completion_time completion_days].freeze

        # Keys inside hashes of multi-value attributes (stones) mapped to the attribute they belong to.
        NESTED_ATTRIBUTE_KEYS = { 'stone' => 'stones', 'color' => 'stones_color' }.freeze

        # Plain product tags (without "key/value") sent as additional_category, matched case-insensitively.
        ADDITIONAL_CATEGORY_TAGS = { 'bestsellery' => 'Bestsellery', 'nowości' => 'Nowości' }.freeze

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
                @variant_completion_days = fetch_variant_completion_days(product_batch)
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

        # Every taxon the product is in, with its parents: Biżuteria > Pierścionki > Zaręczynowe sends
        # Biżuteria, Pierścionki and Zaręczynowe. Roots only name the taxonomy (e.g. Kategorie) and are skipped.
        def additional_category_pairs(product)
          product.taxons.flat_map { |taxon| taxon_names(taxon) }.uniq.map { |name| ['g:additional_category', name] }
        end

        # Names are read in the feed locale; the service is built per locale, so the cache is too.
        def taxon_names(taxon)
          @taxon_names ||= {}
          @taxon_names[taxon.id] ||= taxon.self_and_ancestors.where.not(parent_id: nil).map(&:name).compact_blank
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
            pl: feed_version
          }[locale.to_sym]
        end

        # Temporary channel description: shows which code generated the feed, e.g. "spree_feeds 0.0.1 fd742a6"
        def feed_version
          ['spree_feeds', SpreeFeeds::VERSION, gem_revision].compact.join(' ')
        end

        def gem_revision
          spec = Gem.loaded_specs['spree_feeds']
          return unless spec

          # Installed from git by bundler: .../bundler/gems/spree_feeds-<sha>
          revision = File.basename(spec.full_gem_path)[/-(\h{7,})\z/, 1]
          revision ||= git_head(spec.full_gem_path)
          revision&.first(7)
        end

        # Local path checkout (development)
        def git_head(path)
          output = IO.popen(['git', '-C', path, 'rev-parse', '--short=7', 'HEAD'], err: File::NULL, &:read)
          output.strip.presence if $CHILD_STATUS&.success?
        rescue SystemCallError
          nil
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

        # Metafields, tags and public metadata often carry the same attribute (e.g. style both as
        # a metafield and as a tag), so everything is collected first and each tag/value pair is sent once.
        # extra_pairs (taxon categories) join the same list, so a "Bestsellery" tag and taxon is sent once.
        # item_pairs belong to the item itself (a variant's completion days) and replace the product's
        # pairs with the same tag, so the item never gets two different values of it.
        def attributes_xml(xml, product, extra_pairs = [], item_pairs = [])
          item_tags = item_pairs.map(&:first)
          pairs = metafield_attribute_pairs(product) + public_metadata_attribute_pairs(product) + extra_pairs
          pairs = pairs.reject { |xml_key, _| item_tags.include?(xml_key) } + item_pairs
          pairs.uniq.each { |xml_key, value| xml.tag!(xml_key, value) }
        end

        # Completion days set on the variant itself (for a product without variants: its master).
        # The variant metafield comes first, the variant's public metadata is the fallback.
        def variant_completion_days_pairs(variant)
          value = @variant_completion_days&.dig(variant.id).presence ||
                  (variant.public_metadata || {})['days_completion_time']
          return [] if invalid_property?(value, 'days_completion_time')

          attribute_pairs('days_completion_time', [value])
        end

        # @return [Hash{Integer => String}] { variant_id => completion days } for every variant of the batch
        def fetch_variant_completion_days(products)
          variant_ids = ::Spree::Variant.where(product_id: products.map(&:id)).pluck(:id)
          return {} if variant_ids.empty?

          ::Spree::Metafield
            .where(resource_type: ::Spree::Variant.polymorphic_name, resource_id: variant_ids)
            .joins(:metafield_definition)
            .where(spree_metafield_definitions: { key: VARIANT_COMPLETION_DAYS_KEYS })
            .pluck('spree_metafields.resource_id', 'spree_metafields.value')
            .each_with_object({}) { |(variant_id, value), result| result[variant_id] ||= value.presence }
        end

        def metafield_attribute_pairs(product)
          Array(@metafields_with_keys[product.id]).flat_map do |prod_prop|
            key = attribute_key(prod_prop[:key])
            value = prod_prop[:value]
            next [] if invalid_property?(value, key)

            attribute_pairs(key, split_values(key, value))
          end
        end

        def public_metadata_attribute_pairs(product)
          (product.public_metadata || {}).flat_map do |raw_key, value|
            key = attribute_key(raw_key)
            next [] if invalid_property?(value, key)

            if multi_value_properties.include?(key)
              multi_value_pairs(key, value)
            elsif value.is_a?(Array)
              []
            else
              attribute_pairs(key, [value])
            end
          end
        end

        def attribute_key(key)
          key.to_s.match?(SUBTYPE_KEY_PATTERN) ? SUBTYPE_KEY : key
        end

        def multi_value_pairs(key, value)
          return attribute_pairs(key, split_values(key, value)) if value.is_a?(String)

          Array.wrap(value).flat_map do |item|
            item.is_a?(Hash) ? nested_attribute_pairs(item) : attribute_pairs(key, [item])
          end
        end

        # e.g. stones: [{ stone: 'Szkło', color: 'Bezbarwny', class: 'Brak danych/ inny', weight: '0.00ct' }]
        # Only keys with a feed attribute of their own are kept, the rest is dropped.
        def nested_attribute_pairs(hash)
          hash.flat_map do |nested_key, value|
            key = NESTED_ATTRIBUTE_KEYS[nested_key.to_s]
            key ? attribute_pairs(key, [value]) : []
          end
        end

        def split_values(key, value)
          return [value] unless multi_value_properties.include?(key) && value.is_a?(String)

          value.split(',').map(&:strip)
        end

        def attribute_pairs(key, values)
          xml_key = default_mapping.fetch(key, "c:#{key}")

          values.filter_map do |value|
            next if missing_value?(value) || (value.is_a?(String) && invalid_value?(value))

            [xml_key, format_value(key, value)]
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
                     .where(taggable_id: product_ids, taggable_type: ::Spree::Product.polymorphic_name)
                     .joins(:tag)
                     .pluck('spree_taggings.taggable_id', 'spree_tags.name')

          tag_rows.group_by(&:first).transform_values do |entries|
            entries.filter_map { |(_, tag_name)| tag_attribute(tag_name) }
          end
        end

        def tag_attribute(tag_name)
          category = ADDITIONAL_CATEGORY_TAGS[tag_name.strip.downcase]
          return { key: 'additional_category', value: category } if category

          key, separator, value = tag_name.partition('/')
          return if separator.blank? || key.blank? || value.blank?

          { key: key, value: value }
        end

        def invalid_value?(value)
          return false unless value.is_a?(String)

          normalized = value.strip.downcase
          normalized.match?(PUNCTUATION_ONLY_PATTERN) ||
            PLACEHOLDER_VALUES.include?(normalized) ||
            normalized.match?(PLACEHOLDER_PREFIX_PATTERN)
        end

        # Placeholders are checked value by value in attribute_pairs, after splitting lists,
        # so "brak, elegancki" still sends "Elegancki".
        def invalid_property?(value, key)
          missing_value?(value) || valid_property_names.exclude?(key)
        end

        # `false` is a real value (e.g. engraver), only nil/empty means "no value".
        def missing_value?(value)
          value != false && value.blank?
        end

        def format_value(key, value)
          string = value.to_s.strip
          return ActiveModel::Type::Boolean.new.cast(string.downcase).to_s if boolean_value?(key, string)

          string.capitalize
        end

        def boolean_value?(key, string)
          BOOLEAN_KEYS.include?(key) || BOOLEAN_STRINGS.include?(string.downcase)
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
