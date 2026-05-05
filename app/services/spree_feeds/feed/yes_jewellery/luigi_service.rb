module SpreeFeeds
  module Feed
    module YesJewellery
      class LuigiService < BaseGenerateService
        private

        VALID_PROPERTY_NAMES = %w[
        simple_type ores ore_color finish finish_color stones color themes style occasion collection size
      ].freeze

        MULTI_VALUE_PROPERTIES = %w[
        ores stones themes style occasion
      ].freeze

        def product_body(product, currency, xml_builder)
          I18n.with_locale(@locale) do
            if product_has_variants?(product, currency)
              build_variants_xml(product, xml_builder, currency)
            elsif eligible_price?(product, currency)
              xml_builder.item do |xml|
                product_xml(product, xml, currency)
                properties_xml(xml, product)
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
              properties_xml(xml, product)
            end
          end
        end

        def variant_xml(xml, variant, product, currency)
          slug = I18n.with_locale(I18n.locale) { variant.slug }

          xml.tag!('g:identity', variant.sku)
          xml.tag!('g:title', product.name)
          xml.tag!('g:url', "#{ENV['FRONT_URL']}/#{@locale}/p/#{slug}")
          xml.tag!('g:description', product.description)
          xml.tag!('g:image_link', image_url(variant, 0))
          xml.tag!('g:availability', variant.in_stock? ? 1 : 0)
          price_tags_xml(xml, variant.price_in(currency), product, currency)
          xml.tag!('g:sku', variant.sku)
          xml.tag!('g:item_group_id', "#{@store.id}-#{product.id}")
        end

        def product_xml(product, xml, currency)
          xml.tag!('g:identity', product.sku)
          xml.tag!('g:title', product.name)
          xml.tag!('g:url', "#{ENV['FRONT_URL']}/#{@locale}/p/#{product.slug}")
          xml.tag!('g:description', product.description)
          xml.tag!('g:image_link', image_url(product, 0))
          xml.tag!('g:availability', product.in_stock? ? 1 : 0)
          price_tags_xml(xml, product.price_in(currency), product, currency)
          xml.tag!('g:sku', product.sku)
        end

        def variant_options_xml(xml, variant)
          variant_options(variant).each_with_index do |ops, _index|
            tag_name = "g:#{ops.option_type.presentation_en.downcase.parameterize(separator: '_')}"
            if ops.option_type.name == 'color'
              xml.tag!(tag_name, ops.name)
            elsif ops.option_type.presentation_en.downcase == 'size' && size_adjustment_needed?(variant)
              xml.tag!(tag_name, (ops.presentation.to_i + 40).to_s)
            else
              xml.tag!(tag_name, ops.presentation)
            end
          end
        end

        def size_adjustment_needed?(variant)
          %w[cs sk].include?(@store.default_locale) && variant.sku.start_with?('P', 'O')
        end

        def valid_property_names
          VALID_PROPERTY_NAMES
        end

        def multi_value_properties
          MULTI_VALUE_PROPERTIES
        end
      end
    end
  end
end
