module SpreeFeeds
  module Feed
    module YesJewellery
      class TrustmateService < BaseGenerateService
        private

        VALID_PROPERTY_NAMES = %w[
        simple_type ore_color finish finish_color stones color style occasion
      ].freeze

        MULTI_VALUE_PROPERTIES = %w[
        stones style occasion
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
          xml.tag!('g:id', variant.sku)
          xml.tag!('title', product.name)
          xml.tag!('link', "#{ENV['FRONT_URL']}/#{@locale}/p/#{slug}")
          xml.tag!('description', product.description)
          xml.tag!('g:availability', variant.in_stock? ? 'in_stock' : 'out_of_stock')
          xml.tag!('g:brand', I18n.t('brand_name'))
          xml.tag!('g:currency', currency)
          xml.tag!('g:item_group_id', "#{@store.id}-#{product.id}")
          xml.tag!('g:gtin', gtin(variant))
          xml.tag!('g:image_link', image_url(variant, 0))
          price_tags_xml(xml, variant.price_in(currency), product, currency)
          xml.tag!('g:sku', variant.sku)
        end

        def product_xml(product, xml, currency)
          xml.tag!('g:id', product.sku)
          xml.tag!('title', product.name)
          xml.tag!('link', "#{ENV['FRONT_URL']}/#{@locale}/p/#{product.slug}")
          xml.tag!('description', product.description)
          xml.tag!('g:availability', product.in_stock? ? 'in_stock' : 'out_of_stock')
          xml.tag!('g:brand', I18n.t('brand_name'))
          xml.tag!('g:currency', currency)
          xml.tag!('g:gtin', gtin(product))
          xml.tag!('g:image_link', image_url(product, 0))
          price_tags_xml(xml, product.price_in(currency), product, currency)
          xml.tag!('g:sku', product.sku)
        end

        def variant_options_xml(xml, variant)
          variant_options(variant).each_with_index do |ops, index|
            tag_name = "g:#{ops.option_type.presentation_en.downcase.parameterize(separator: '_')}"
            if ops.option_type.name == 'color'
              xml.tag!(tag_name, ops.name)
              xml.tag!("g:custom_label_#{index}", ops.name) unless index > 4
            elsif ops.option_type.presentation_en.downcase == 'size'
              xml.tag!(tag_name, ops.presentation)
            else
              xml.tag!(tag_name, ops.presentation)
              xml.tag!("g:custom_label_#{index}", ops.presentation) unless index > 4
            end
          end
        end

        def variants_to_feed(all_variants)
          unique_variants_to_check = all_variants.uniq(&:sku)
          variants_to_feed = []
          unique_variants_to_check.each do |variant|
            # If there is any variant in_stock with this sku, pick it, otherwise pick the variant
            variant_in_stock = all_variants.find { |x| x.sku == variant.sku && x.in_stock? } || variant
            variants_to_feed << variant_in_stock
          end
          variants_to_feed
        end

        def valid_property_names
          VALID_PROPERTY_NAMES
        end

        def multi_value_properties
          MULTI_VALUE_PROPERTIES
        end

        def default_mapping
          XML_KEY_MAP
        end
      end
    end
  end
end
