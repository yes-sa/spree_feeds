module SpreeFeeds
  module Feed
    module VeronaPl
      class SyneriseService < BaseGenerateService
        private

        VALID_METAFIELD_DEFINITIONS_KEYS = %w[
        simple_type ores ore_color finish finish_color stones
        color for_whom themes style occasion collection quality milessimal_fineness tangle_type earring_clasp rozmiar
        possible_engraver metal
      ].freeze

        MULTI_VALUE_METAFIELD_DEFINITIONS_KEYS = %w[
        ores stones for_whom themes style occasion
      ].freeze

        def product_body(product, currency, xml_builder)
          I18n.with_locale(@locale) do
            if product_has_variants?(product, currency)
              build_variants_xml(product, xml_builder, currency)
            elsif eligible_price?(product, currency)
              xml_builder.item do |xml|
                product_xml(product, xml, currency)
                metafields_xml(xml, product)
                public_metadata_xml(xml, product)
                additional_categories(xml, product)
              end
            end
          end
        end

        def build_variants_xml(product, xml_builder, currency)
          variants_to_feed(product.variants).each do |variant|
            next unless eligible_price?(variant, currency)

            xml_builder.item do |xml|
              variant_xml(xml, variant, product, currency)
              variant_options_xml(xml, variant)
              metafields_xml(xml, product)
              public_metadata_xml(xml, product)
              additional_categories(xml, product)
            end
          end
        end

        def variant_xml(xml, variant, product, currency) # rubocop:disable Metrics/AbcSize
          slug = I18n.with_locale(I18n.locale) { variant.slug }

          xml.tag!('g:id', variant.sku)
          xml.tag!('g:brand', I18n.t('brand_name'))
          xml.tag!('g:gender', 'unisex')
          xml.tag!('title', product.name)
          xml.tag!('link', "#{ENV['FRONT_URL']}/#{@locale}/p/#{slug}")
          xml.tag!('description', product.description)
          xml.tag!('g:image_link', image_url(variant, 0))
          xml.tag!('g:hover_image_link', image_url(variant, 1))
          xml.tag!('g:availability', variant.in_stock? ? 'in_stock' : 'out_of_stock')
          price_tags_xml(xml, variant.price_in(currency), product, currency)
          xml.tag!('g:sku', variant.sku)
          xml.tag!('c:model_sku', model_sku(variant.sku))
          xml.tag!('g:item_group_id', "#{@store.id}-#{product.id}")
          xml.tag!('c:completion_days', variant.public_metadata['days_completion_time']) unless variant.public_metadata['days_completion_time'].blank?

          dimensions(variant, xml)
        end

        def product_xml(product, xml, currency)
          xml.tag!('g:id', product.sku)
          xml.tag!('g:brand', I18n.t('brand_name'))
          xml.tag!('g:gender', 'unisex')
          xml.tag!('title', product.name)
          xml.tag!('link', "#{ENV['FRONT_URL']}/#{@locale}/p/#{product.slug}")
          xml.tag!('description', product.description)
          xml.tag!('g:image_link', image_url(product, 0))
          xml.tag!('g:hover_image_link', image_url(product, 1))
          xml.tag!('g:availability', product.in_stock? ? 'in_stock' : 'out_of_stock')
          price_tags_xml(xml, product.price_in(currency), product, currency)
          xml.tag!('g:sku', product.sku)
          xml.tag!('c:model_sku', model_sku(product.sku))
          xml.tag!('c:completion_days', product.master.public_metadata['days_completion_time']) unless product.master.public_metadata['days_completion_time'].blank?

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
          XML_KEY_MAP
        end
      end
    end
  end
end
