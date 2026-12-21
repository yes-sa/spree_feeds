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
        # A serialized hash ('{:stone=>"x", :color=>"y"}') is one broken value, not a list: split on
        # commas, its fragments would each pass the placeholder check, so it is rejected whole.
        SERIALIZED_HASH_PATTERN = /\A\s*\{:\w+=>/

        # Attributes Synerise expects as plain "true"/"false" regardless of how they are stored
        # (metafield "False", tag "false", "0"/"1", JSON boolean).
        BOOLEAN_KEYS = %w[possible_engraver].freeze
        BOOLEAN_STRINGS = %w[true false].freeze

        # Subtypes come per product type (subtype_rings/wielokamieniowy, Subtype_earrings/...),
        # Synerise gets them all as one attribute, c:subcategory. Matched case-insensitively.
        SUBTYPE_KEY = 'subtype'.freeze
        SUBTYPE_KEY_PATTERN = /\Asubtype/i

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

        # Product and variant data the feed reads from metafields. Keys are
        # duplicated here rather than taken from the host application, because
        # the gem must not depend on its classes.
        PIM_NAMESPACE = 'pim'
        IMAGES_KEY = 'images'
        OMNIBUS_KEY = 'omnibus_directive_price'
        VARIANT_NAMESPACE = 'variant'
        COMPLETION_TIME_KEY = 'days_completion_time'
        # The PIM parent SKU, shared by every stone weight of one model (the host application's
        # ProductsWorker writes it from parent_sku); the feed groups items by it.
        MASTER_SKU_KEY = 'stone_group_sku'.freeze
        # The product's own PIM key, the 5.x master SKU (sizes zeroed: AB12345-CD000-...); Spree 6
        # keeps it in verona.master_sku (Verona::Pim::MasterSku in the host application).
        PRODUCT_KEY_NAMESPACE = 'verona'.freeze
        PRODUCT_KEY_KEY = 'master_sku'.freeze

        # Spree 6 custom fields (Spree 5 metafields): raw value column, read without the typed models.
        FIELDS_TABLE = 'spree_custom_fields'.freeze
        DEFINITIONS_TABLE = 'spree_custom_field_definitions'.freeze

        # Which metafields to batch-load per product batch, by resource type.
        FEED_METAFIELDS = {
          'Spree::Product' => [
            [PIM_NAMESPACE, IMAGES_KEY], [PIM_NAMESPACE, MASTER_SKU_KEY], [PRODUCT_KEY_NAMESPACE, PRODUCT_KEY_KEY]
          ],
          'Spree::Variant' => [
            [PIM_NAMESPACE, IMAGES_KEY], [PIM_NAMESPACE, OMNIBUS_KEY], [VARIANT_NAMESPACE, COMPLETION_TIME_KEY]
          ]
        }.freeze

        def initialize(store, locale)
          @store = store
          @locale = locale
        end

        # Spree 6 keeps the store's own-locale content in the base columns and reads them only for
        # +Spree::Current.content_locale+, which a request sets and a rake task does not (it would be the app's
        # default locale, en). Collections migrated from 5.x taxons have no translation rows, so without this
        # their names and permalinks read nil and g:additional_category loses every category.
        def call
          content_locale = ::Spree::Current.respond_to?(:with_content_locale) ? @store.default_locale : nil
          return generate unless content_locale

          ::Spree::Current.with_content_locale(content_locale) { generate }
        end

        private

        def generate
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

        # Every taxon the product is in, with its parents: Biżuteria > Pierścionki > Zaręczynowe sends
        # Biżuteria, Pierścionki and Zaręczynowe. Roots only name the taxonomy (e.g. Kategorie) and are skipped.
        #
        # Spree 6: 5.x taxons are categories (manual) and collections (automatic, flat). Both kept their 5.x
        # permalink path (`bizuteria/pierscionki/zareczynowe`), so a node's parents are the categories and
        # collections at each prefix of it; the root (first segment) is skipped, as before.
        def additional_category_pairs(product)
          taxon_nodes(product).flat_map { |node| taxon_names(node) }.uniq.map { |name| ['g:additional_category', name] }
        end

        def taxon_nodes(product)
          product.categories.to_a + product.collections.to_a
        end

        # Names are read in the feed locale; the service is built per locale, so the cache is too.
        def taxon_names(node)
          @taxon_names ||= {}
          @taxon_names[node.permalink] ||= begin
            segments = node.permalink.to_s.split('/')
            (2..segments.size).filter_map { |length| node_name(taxon_node_by_permalink(segments.first(length).join('/'))) }
          end
        end

        def taxon_node_by_permalink(permalink)
          @taxon_nodes_by_permalink ||= (::Spree::Collection.where(store_id: @store.id).to_a +
                                         ::Spree::Category.where(store_id: @store.id).to_a).reverse.index_by(&:permalink)
          @taxon_nodes_by_permalink[permalink]
        end

        # The translated name, else the base column (5.x data keeps names there).
        def node_name(node)
          return if node.nil?

          (node.name.presence || node.read_attribute(:name)).presence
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
            xml.tag!('g:price', regular_price)
            xml.tag!('g:sale_price', "#{price_obj.amount} #{currency}")
            # TODO: EK-433 https://yesbizuteria.atlassian.net/browse/EK-433
            xml.tag!('g:omnibus_price', "#{omnibus_price(price_obj)} #{currency}")
          else
            xml.tag!('g:price', "#{price_obj.amount} #{currency}")
          end
        end

        # We display all sale objects unless we want to whitelist only products
        # with taxons defined in ENV['PROMOTIONS_TAXON_IDS']
        def obj_on_sale(product, price_obj)
          if promotion_ids.present?
            defined?(price_obj.compare_at_price) && price_obj.compare_at_price.present? &&
              in_promotion_taxon?(product)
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

        # Metafields and tags often carry the same attribute (e.g. style both as a metafield and as
        # a tag), so everything is collected first and each tag/value pair is sent once.
        # extra_pairs (taxon categories) join the same list, so a "Bestsellery" tag and taxon is sent once.
        # Values are compared normalized and the first pair wins, so a metafield beats the same value
        # from a tag.
        # item_pairs belong to the item itself (a variant's completion days) and replace the product's
        # pairs with the same tag, so the item never gets two different values of it.
        def attributes_xml(xml, product, extra_pairs = [], item_pairs = [])
          item_tags = item_pairs.map(&:first)
          pairs = metafield_attribute_pairs(product) + extra_pairs
          pairs = pairs.reject { |xml_key, _| item_tags.include?(xml_key) } + item_pairs
          pairs
            .uniq { |xml_key, value| [xml_key, normalized_property_part(value)] }
            .each { |xml_key, value| xml.tag!(xml_key, value) }
        end

        # Completion days set on the variant itself (for a product without variants: its master),
        # read from the variant metafield batch-loaded by +fetch_feed_metafields+.
        def variant_completion_days_pairs(variant)
          value = completion_time(variant)
          return [] if invalid_property?(value, COMPLETION_TIME_KEY)

          attribute_pairs(COMPLETION_TIME_KEY, [value])
        end

        # Metafields and tags loaded for the current batch by +fetch_metafield_properties+.
        def metafield_attribute_pairs(product)
          Array((@metafields_with_keys || {})[product.id]).flat_map do |prod_prop|
            key = attribute_key(prod_prop[:key])
            value = prod_prop[:value]
            next [] if invalid_property?(value, key)

            attribute_pairs(key, split_values(key, value))
          end
        end

        def attribute_key(key)
          key.to_s.match?(SUBTYPE_KEY_PATTERN) ? SUBTYPE_KEY : key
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

        # Product properties for the current batch, keyed by product id.
        #
        # Two sources fill one list: metafields (where PIM now writes) and
        # ActsAsTaggableOn tags ("key/value" in the tag name). They are
        # concatenated -- metafields first, so a run is reproducible -- rather
        # than one replacing the other, which is what +Hash#merge!+ on a
        # product-keyed hash used to do: a single tag dropped every property a
        # product had as a metafield.
        #
        # One key can exist in several namespaces on the same product, because
        # PIM writes a value to every definition matching the key (pim.themes
        # and pdp_details.themes both get it). That is deliberately treated as
        # several values of one property rather than filtered down to a single
        # namespace: +VALID_METAFIELD_DEFINITIONS_KEYS+ whitelists bare keys,
        # most of the whitelisted ones exist outside the +pim+ namespace, and
        # the keys in +MULTI_VALUE_METAFIELD_DEFINITIONS_KEYS+ already map to
        # several tags. Equal values collapse in the deduplication below.
        #
        # @return [Hash{Integer => Array<Hash>}] { product_id => [{ key:, value: }, ...] }
        def fetch_metafield_properties(products)
          product_ids = products.map(&:id)
          metafields = metafield_attributes(product_ids)
          tags = tag_attributes(product_ids)

          product_ids.each_with_object({}) do |product_id, result|
            properties = metafields.fetch(product_id, []) + tags.fetch(product_id, [])
            next if properties.empty?

            result[product_id] = properties.uniq { |property| property_fingerprint(property) }
          end
        end

        # Only whitelisted keys are read: +invalid_property?+ drops every other
        # key anyway, and a batch covers 1000 products. Subtypes are stored per
        # product type (subtype_rings, ...) and become the whitelisted +subtype+
        # only in +attribute_key+, so they are matched by prefix.
        def metafield_attributes(product_ids)
          ::Spree::CustomField
            .where(resource_type: 'Spree::Product', resource_id: product_ids)
            .joins(:custom_field_definition)
            .where(
              "#{DEFINITIONS_TABLE}.key IN (?) OR #{DEFINITIONS_TABLE}.key LIKE ?",
              valid_property_names, "#{SUBTYPE_KEY}%"
            )
            .pluck(
              "#{FIELDS_TABLE}.resource_id",
              "#{DEFINITIONS_TABLE}.key",
              "#{FIELDS_TABLE}.value"
            )
            .group_by(&:first)
            .transform_values do |entries|
              entries.map { |(_, key, value)| { key: key, value: value.to_s } }
            end
        end

        # Tag names carry the property as "key/value", e.g. "themes/basic".
        # +invalid_property?+ stays the gate for the key, as for any other
        # property value.
        def tag_attributes(product_ids)
          tag_rows = ActsAsTaggableOn::Tagging
                     .where(taggable_id: product_ids, taggable_type: ::Spree::Product.polymorphic_name)
                     .joins(:tag)
                     .pluck('spree_taggings.taggable_id', 'spree_tags.name')

          tag_rows.group_by(&:first).transform_values do |entries|
            entries.filter_map { |(_, tag_name)| tag_attribute(tag_name) }
          end
        end

        # The sources spell the same value differently and the emitter
        # capitalizes it on the way out, so "Basic" and " basic" are one value.
        def property_fingerprint(property)
          [normalized_property_part(property[:key]), normalized_property_part(property[:value])]
        end

        def normalized_property_part(value)
          value.to_s.downcase.gsub(/\s+/, ' ').strip
        end

        def tag_attribute(tag_name)
          category = ADDITIONAL_CATEGORY_TAGS[tag_name.strip.downcase]
          return { key: 'additional_category', value: category } if category

          # +partition+, not +split+: only the first slash separates the key, so
          # "earring_clasp/zatrzask/walizki" is the single value "zatrzask/walizki".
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
        # so "brak, elegancki" still sends "Elegancki". A serialized hash is rejected before the split.
        def invalid_property?(value, key)
          missing_value?(value) || valid_property_names.exclude?(key) || serialized_hash?(value)
        end

        def serialized_hash?(value)
          value.is_a?(String) && value.match?(SERIALIZED_HASH_PATTERN)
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

        # PROMOTIONS_TAXON_IDS holds 5.x taxon ids. Categories kept their ids; automatic taxons became
        # collections with new ids and are found through the 5.x slug history of the taxon (its permalink).
        def in_promotion_taxon?(product)
          product.categories.where(id: promotion_ids).exists? ||
            product.collections.where(permalink: promotion_collection_permalinks).exists?
        end

        def promotion_collection_permalinks
          @promotion_collection_permalinks ||=
            FriendlyId::Slug.where(sluggable_type: 'Spree::Taxon', sluggable_id: promotion_ids).pluck(:slug)
        end

        # @param
        # obj [Spree::Product, Spree::Variant]
        # index [Integer]
        def image_url(obj, index)
          images_for(obj)[index]&.dig('url')
        end

        # The PIM gtin lands on the +barcode+ column (ProductsWorker).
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

          parse_images(feed_metafield(obj, PIM_NAMESPACE, IMAGES_KEY)) || []
        end

        def completion_time(obj)
          feed_metafield(obj, VARIANT_NAMESPACE, COMPLETION_TIME_KEY).presence
        end

        # Every stone weight of one model (PZ01321-BB000-DIW000-D25, -D14, ...) is a product of its
        # own; PIM's master SKU (PZ01321-BB000-DIW000-000) ties them together. A product without
        # one is its own group, keyed as on 5.x: by its PIM key, else by its SKU.
        def item_group_id(product)
          key = ['Spree::Product', product.id]

          resource_metafield(key, PIM_NAMESPACE, MASTER_SKU_KEY).presence ||
            resource_metafield(key, PRODUCT_KEY_NAMESPACE, PRODUCT_KEY_KEY).presence ||
            product.sku
        end

        # The Omnibus directive price PIM sends per variant (PricesWorker in the
        # host application writes it to pim.omnibus_directive_price). Spree's own
        # Price#prior_price is a different number: the lowest price of 30 days.
        # Read by +variant_id+, so the price does not have to load its variant.
        def omnibus_price(price_obj)
          resource_metafield(['Spree::Variant', price_obj.variant_id], PIM_NAMESPACE, OMNIBUS_KEY).presence
        end

        def feed_metafield(obj, namespace, key)
          resource_metafield(resource_key(obj), namespace, key)
        end

        # Reads the value batch-loaded for the current product batch. A loaded
        # batch is trusted even when it holds nothing for this record, so a feed
        # run costs no query per product or variant.
        def resource_metafield((resource_type, resource_id), namespace, key)
          return @feed_metafields.dig([resource_type, resource_id], "#{namespace}.#{key}") if @feed_metafields

          ::Spree::CustomField
            .joins(:custom_field_definition)
            .where(resource_type: resource_type, resource_id: resource_id)
            .where(DEFINITIONS_TABLE => { namespace: namespace, key: key })
            .pick("#{FIELDS_TABLE}.value")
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

        # +pairs+ is a list of [namespace, key]. Filtering the two columns
        # separately would match their cartesian product instead, e.g. the
        # nonexistent 'pim.days_completion_time' for a variant.
        def metafield_rows(resource_type, ids, pairs)
          return [] if pairs.empty?

          base = ::Spree::CustomField
                 .joins(:custom_field_definition)
                 .where(resource_type: resource_type, resource_id: ids)

          pairs
            .map { |namespace, key| base.where(DEFINITIONS_TABLE => { namespace: namespace, key: key }) }
            .reduce(:or)
            .pluck(
              "#{FIELDS_TABLE}.resource_id",
              "#{DEFINITIONS_TABLE}.namespace",
              "#{DEFINITIONS_TABLE}.key",
              "#{FIELDS_TABLE}.value"
            )
        end

        # @return [Array<Hash>, nil] nil when there is no metafield or it does not parse
        def parse_images(raw)
          return if raw.blank?

          parsed = raw.is_a?(String) ? JSON.parse(raw) : raw
          Array.wrap(parsed).select { |image| image.is_a?(Hash) }
        rescue JSON::ParserError
          nil
        end

        def resource_key(obj)
          klass = obj.class
          klass = klass.base_class if klass.respond_to?(:base_class)

          [klass.name, obj.id]
        end
      end
    end
  end
end
