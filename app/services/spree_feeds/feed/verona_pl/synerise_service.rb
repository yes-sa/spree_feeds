module SpreeFeeds
  module Feed
    module VeronaPl
      class SyneriseService < BaseGenerateService
        private

        VALID_METAFIELD_DEFINITIONS_KEYS = %w[
          simple_type ore ores finish finish_color stones
          color for_whom themes style occasion collection quality milessimal_fineness tangle_type earring_clasp rozmiar
          possible_engraver metal days_completion_time subcategory material_color fineness main_color stones_color
          stones_type completion_days length lenght additional_category subtype
        ].freeze

        BRAND_KEY = 'brand'.freeze
        DEFAULT_BRAND = 'VERONA'.freeze

        # The metal comes as "ore" from PIM ("Złoto 585"); older data has "ores". ore_color is the
        # metal's colour ("żółty"), not the metal, and is not sent at all.
        TAG_ATTRIBUTE_MAPPING = {
          'ore' => 'c:metal',
          'ores' => 'c:metal',
          'themes' => 'c:themes',
          'subcategory' => 'c:subcategory',
          'subtype' => 'c:subcategory',
          'material_color' => 'c:material_color',
          'milessimal_fineness' => 'c:fineness',
          'fineness' => 'c:fineness',
          'main_color' => 'c:main_color',
          'style' => 'c:style',
          'stones' => 'c:stones',
          'stones_color' => 'c:stones_color',
          'stones_type' => 'c:stones_type',
          'occasion' => 'c:occasion',
          'quality' => 'c:quality',
          'tangle_type' => 'c:tangle_type',
          'collection' => 'c:collection',
          'for_whom' => 'c:for_whom',
          'days_completion_time' => 'c:completion_days',
          'completion_days' => 'c:completion_days',
          'length' => 'c:length',
          'lenght' => 'c:length',
          'additional_category' => 'g:additional_category'
        }.freeze

        MULTI_VALUE_METAFIELD_DEFINITIONS_KEYS = %w[
          ore ores stones for_whom themes style occasion
        ].freeze

        # A product with variants is sent only as its variants: the master SKU of a sized product is
        # virtual (size 00). A product without variants is sold through its master, whose SKU is real.
        #
        # Spree 6 has no master: a 5.x simple product's master is its default variant (same row and id), and
        # "with variants" means variants carrying option values (5.x: any variant besides the master;
        # Spree 6 +has_variants?+ means more than one variant).
        def product_body(product, currency, xml_builder)
          I18n.with_locale(@locale) do
            categories = additional_category_pairs(product)

            if option_variants(product).any?
              build_variants_xml(product, xml_builder, currency, categories)
            elsif eligible_price?(product, currency)
              xml_builder.item do |xml|
                product_xml(product, xml, currency)
                attributes_xml(xml, product, categories, variant_completion_days_pairs(product.default_variant))
              end
            end
          end
        end

        def option_variants(product)
          product.variants.to_a.select { |variant| variant.option_values.any? }
        end

        # One item per SKU, so g:id and g:sku are always the same value.
        def build_variants_xml(product, xml_builder, currency, categories)
          variants = option_variants(product).select { |variant| variant.sku.present? }

          variants_to_feed(variants).each do |variant|
            next unless eligible_price?(variant, currency)

            xml_builder.item do |xml|
              variant_xml(xml, variant, product, currency, variants.select { |v| v.sku == variant.sku })
              variant_options_xml(xml, variant)
              attributes_xml(xml, product, categories, variant_completion_days_pairs(variant))
            end
          end
        end

        # stock_variants: every variant sharing the SKU; the item is in stock when any of them has stock.
        def variant_xml(xml, variant, product, currency, stock_variants = [variant])
          slug = I18n.with_locale(I18n.locale) { product.slug }
          quantity = stock_variants.sum { |stock_variant| feed_quantity(stock_variant) }

          xml.tag!('g:id', variant.sku)
          xml.tag!('g:brand', brand_name(product))
          xml.tag!('g:gender', 'unisex')
          xml.tag!('g:title', product.name)
          xml.tag!('g:link', "#{@store.storefront_url}/#{@locale}/products/#{slug}")
          xml.tag!('g:description', product.description)
          xml.tag!('g:image_link', image_url(variant, 0))
          xml.tag!('c:hover_image_link', image_url(variant, 1))
          availability_xml(xml, quantity)
          price_tags_xml(xml, variant.price_in(currency), product, currency)
          xml.tag!('g:sku', variant.sku)
          xml.tag!('c:variant_id', variant.id)
          xml.tag!('c:model_sku', model_sku(variant.sku))
          xml.tag!('g:item_group_id', item_group_id(product))
          variant_completion_time = completion_time(variant)
          xml.tag!('c:completion_time', variant_completion_time) if variant_completion_time.present?

          dimensions(variant, xml)
        end

        def product_xml(product, xml, currency)
          slug = I18n.with_locale(I18n.locale) { product.slug }

          xml.tag!('g:id', product.sku)
          xml.tag!('g:brand', brand_name(product))
          xml.tag!('g:gender', 'unisex')
          xml.tag!('g:title', product.name)
          xml.tag!('g:link', "#{@store.storefront_url}/#{@locale}/products/#{slug}")
          xml.tag!('g:description', product.description)
          xml.tag!('g:image_link', image_url(product, 0))
          xml.tag!('c:hover_image_link', image_url(product, 1))
          availability_xml(xml, feed_quantity(product))
          price_tags_xml(xml, product.price_in(currency), product, currency)
          xml.tag!('g:sku', product.sku)
          # A product without variants is sold through its master variant (Spree 6: the default variant)
          xml.tag!('c:variant_id', product.default_variant.id)
          xml.tag!('c:model_sku', model_sku(product.sku))
          xml.tag!('g:item_group_id', item_group_id(product))
          master_completion_time = completion_time(product.default_variant)
          xml.tag!('c:completion_time', master_completion_time) if master_completion_time.present?

          dimensions(product, xml)
        end

        def variant_options_xml(xml, variant)
          variant_options(variant).each_with_index do |ops, _index|
            next if ops.name.blank?

            option_name = ops.option_type.name.downcase.parameterize(separator: '_')
            tag_name = "g:#{option_name}"
            if ops.option_type.name == 'color'
              xml.tag!(tag_name, ops.name)
              xml.tag!("c:custom_label_#{option_name}", ops.name)
            elsif ops.option_type.name.downcase == 'size'
              xml.tag!(tag_name, ops.name)
            else
              xml.tag!(tag_name, ops.name)
              xml.tag!("c:custom_label_#{option_name}", ops.name)
            end
          end
        end

        # Brand comes from the "brand/XXX" tag and keeps its spelling. Products without the tag, or with
        # a placeholder in it ("brand/nil"), are Verona's own.
        def brand_name(product)
          properties = Array((@metafields_with_keys || {})[product.id])
          brands = properties.filter_map { |property| property[:value].strip if property[:key] == BRAND_KEY }

          brands.find { |brand| !invalid_value?(brand) } || DEFAULT_BRAND
        end

        def model_sku(sku)
          sku[2, 5]
        end

        def dimensions(variant, xml)
          return unless variant.height && variant.width && variant.depth

          xml.tag!('c:dimensions', "#{variant.height}/#{variant.width}/#{variant.depth}")
        end

        def valid_property_names
          VALID_METAFIELD_DEFINITIONS_KEYS
        end

        def multi_value_properties
          MULTI_VALUE_METAFIELD_DEFINITIONS_KEYS
        end

        def default_mapping
          XML_KEY_MAP.merge(TAG_ATTRIBUTE_MAPPING)
        end

        def price_tags_xml(xml, price_obj, product, currency)
          unless obj_on_sale(product, price_obj)
            xml.tag!('g:price', "#{price_obj.amount} #{currency}")
            return
          end

          xml.tag!('g:price', "#{price_obj.compare_at_price} #{currency}")
          xml.tag!('g:sale_price', "#{price_obj.amount} #{currency}")

          omnibus = omnibus_price(price_obj)
          xml.tag!('c:omnibus_price', "#{omnibus} #{currency}") if omnibus.present?
        end

        # Availability follows the stock entries, so in_stock always comes with a positive quantity.
        def availability_xml(xml, quantity)
          xml.tag!('g:availability', quantity.positive? ? 'in_stock' : 'out_of_stock')
          xml.tag!('c:quantity', quantity)
        end

        # Spree 6 StockLevel (5.x StockItem); a product sums its variants' levels.
        def stock_levels_of(item)
          item.respond_to?(:stock_levels) ? item.stock_levels : item.stock_items
        end

        def feed_quantity(item)
          quantity = item.total_on_hand
          quantity = stock_levels_of(item).sum(&:count_on_hand) unless quantity.finite?

          [quantity.to_i, 0].max
        end
      end
    end
  end
end
