# frozen_string_literal: true

require 'rails_helper'

RSpec.describe SpreeFeeds::Feed::VeronaPl::SyneriseService do
  subject(:service) { described_class.allocate }

  describe 'tag attributes' do
    let!(:product) do
      create(
        :product,
        tag_list: [
          'stones_color/żółty / szampański',
          'stones_color/biały',
          'collection/nil',
          'unrelated/value'
        ]
      )
    end

    it 'keeps everything after the first slash as one value' do
      attributes = service.send(:fetch_metafield_properties, [product]).fetch(product.id)

      expect(attributes).to include(
        { key: 'stones_color', value: 'żółty / szampański' },
        { key: 'stones_color', value: 'biały' }
      )
    end

    it 'maps approved business attributes to c-prefixed XML fields' do
      expect(service.send(:valid_property_names)).to include('stones_color', 'material_color', 'stones_type', 'length')
      expect(service.send(:default_mapping)).to include(
        'stones_color' => 'c:stones_color',
        'material_color' => 'c:material_color',
        'simple_type' => 'g:product_type',
        'style' => 'c:style',
        'length' => 'c:length',
        'ore' => 'c:metal',
        'ores' => 'c:metal',
        'themes' => 'c:themes'
      )
    end

    # ore_color is the metal's colour ("żółty"), not the metal: Synerise read it as c:metal.
    it 'does not send the metal colour' do
      expect(service.send(:valid_property_names)).not_to include('ore_color')
    end

    it 'still rejects nil placeholders and attributes outside the allowlist' do
      expect(service.send(:invalid_value?, 'nil')).to be(true)
      expect(service.send(:invalid_property?, 'value', 'unrelated')).to be(true)
    end
  end

  describe 'core Synerise fields' do
    let(:store) { instance_double(Spree::Store, id: 1, storefront_url: 'https://verona.pl') }
    let(:product) do
      instance_double(
        Spree::Product,
        id: 2,
        sku: 'AB12345',
        master: instance_double(Spree::Variant, id: 501),
        name: 'Produkt',
        description: 'Opis',
        slug: 'produkt',
        in_stock?: true,
        total_on_hand: 12,
        price_in: price,
        height: nil,
        width: nil,
        depth: nil
      )
    end
    let(:price) { instance_double(Spree::Price, amount: 100, compare_at_price: nil) }

    before do
      service.instance_variable_set(:@store, store)
      service.instance_variable_set(:@locale, 'pl')
      # An empty batch: loaded, holding nothing, so no read falls back to a query.
      service.instance_variable_set(:@feed_metafields, {})
    end

    it 'uses the g namespace for title, link and description' do
      xml = Builder::XmlMarkup.new

      service.send(:product_xml, product, xml, 'PLN')

      expect(xml.target!).to include('<g:title>', '<g:link>', '<g:description>')
    end

    # What an importer reads after parsing the XML, for a product and for a variant item.
    def imported_fields(product)
      variant = instance_double(
        Spree::Variant, id: 502, sku: 'AB12345-14', total_on_hand: 1, price_in: price, height: nil, width: nil, depth: nil
      )

      { product_xml: [product], variant_xml: [variant, product] }.map do |method, records|
        xml = Builder::XmlMarkup.new
        arguments = method == :product_xml ? [*records, xml] : [xml, *records]
        service.send(method, *arguments, 'PLN')
        item = Nokogiri::XML("<item xmlns:g='g' xmlns:c='c'>#{xml.target!}</item>", &:strict)
        %w[link title description].to_h { |field| [field, item.at_xpath("//g:#{field}").text] }
      end
    end

    it 'sends link, title and description as plain values, without a literal CDATA wrapper' do
      allow(product).to receive_messages(name: 'Pierścionek "A" & B', description: '<p>Opis & więcej</p>')

      expect(imported_fields(product)).to all(
        eq(
          'link' => 'https://verona.pl/pl/products/produkt',
          'title' => 'Pierścionek "A" & B',
          'description' => '<p>Opis & więcej</p>'
        )
      )
    end

    it 'sends an empty description when the product has none' do
      allow(product).to receive(:description).and_return(nil)

      expect(imported_fields(product)).to all(include('description' => ''))
    end

    it 'includes the master variant id for a product without variants' do
      xml = Builder::XmlMarkup.new

      service.send(:product_xml, product, xml, 'PLN')

      expect(xml.target!).to include('<c:variant_id>501</c:variant_id>')
    end

    it 'includes the product stock quantity' do
      xml = Builder::XmlMarkup.new

      service.send(:product_xml, product, xml, 'PLN')

      expect(xml.target!).to include('<c:quantity>12</c:quantity>')
    end

    it 'includes zero quantity for an out-of-stock product' do
      allow(product).to receive_messages(total_on_hand: 0, in_stock?: false)
      xml = Builder::XmlMarkup.new

      service.send(:product_xml, product, xml, 'PLN')

      expect(xml.target!).to include(
        '<g:availability>out_of_stock</g:availability>',
        '<c:quantity>0</c:quantity>'
      )
    end

    it 'includes the individual variant stock quantity' do
      variant = instance_double(
        Spree::Variant,
        id: 502,
        sku: 'AB12345-14',
        option_values: [],
        in_stock?: true,
        total_on_hand: 23,
        price_in: price,
        height: nil,
        width: nil,
        depth: nil
      )
      xml = Builder::XmlMarkup.new

      service.send(:variant_xml, xml, variant, product, 'PLN')

      expect(xml.target!).to include('<c:quantity>23</c:quantity>')
    end

    it 'sends the hover image in the c namespace' do
      images = [{ 'url' => 'https://cdn/1.jpg' }, { 'url' => 'https://cdn/2.jpg' }].to_json
      service.instance_variable_set(:@feed_metafields, { ['Spree::Variant', 502] => { 'pim.images' => images } })
      allow(service).to receive(:resource_key).and_return(['Spree::Variant', 502])
      xml = Builder::XmlMarkup.new

      service.send(:product_xml, product, xml, 'PLN')

      expect(xml.target!).to include(
        '<g:image_link>https://cdn/1.jpg</g:image_link>',
        '<c:hover_image_link>https://cdn/2.jpg</c:hover_image_link>'
      )
    end
  end

  describe 'brand' do
    let(:store) { Spree::Store.default || create(:store) }

    def brands_for(product)
      service.instance_variable_set(:@store, store)
      service.instance_variable_set(:@locale, 'en')
      service.instance_variable_set(:@metafields_with_keys, service.send(:fetch_metafield_properties, [product]))
      xml = Builder::XmlMarkup.new
      service.send(:product_body, product, 'USD', xml)
      xml.target!.scan(%r{<([gc]:brand)>([^<]*)</}).map { |tag, value| "#{tag}=#{value}" }
    end

    it 'sends the value of the brand tag as it is written' do
      expect(brands_for(create(:product, price: 100, tag_list: ['brand/YES Love']))).to eq(['g:brand=YES Love'])
    end

    it 'sends VERONA when the product has no brand tag' do
      expect(brands_for(create(:product, price: 100, tag_list: ['themes/basic']))).to eq(['g:brand=VERONA'])
    end

    it 'sends VERONA when the product has no tags at all' do
      expect(brands_for(create(:product, price: 100))).to eq(['g:brand=VERONA'])
    end

    ['brand/', 'brand/nil', 'brand/brak'].each do |tag|
      it "sends VERONA when the brand tag has no value (#{tag})" do
        expect(brands_for(create(:product, price: 100, tag_list: [tag]))).to eq(['g:brand=VERONA'])
      end
    end

    it 'sends the product brand with each of its variants' do
      product = create(:product, price: 100, tag_list: ['brand/YES'])
      create(:variant, product: product, sku: 'PK12345-ZK012-000000-000', price: 100)
      create(:variant, product: product, sku: 'PK12345-ZK013-000000-000', price: 100)

      expect(brands_for(product.reload)).to eq(['g:brand=YES', 'g:brand=YES'])
    end
  end

  describe 'placeholder values' do
    def output_for(metafields)
      service.instance_variable_set(:@metafields_with_keys, { 1 => metafields })
      xml = Builder::XmlMarkup.new
      service.send(:attributes_xml, xml, instance_double(Spree::Product, id: 1))
      xml.target!
    end

    [
      'Brak kolekcji', 'BRAK KOLEKCJI', 'brak', 'Brak danych/ inny', 'bez wykończeń', 'Bez wykończeń/brak danych',
      'N/A', 'n/a', 'null', 'NULL', 'nil', 'undefined', 'none', '-', '.', '-.', ' - ', 'test', 'xxx', 'XXX'
    ].each do |placeholder|
      it "does not send the attribute for #{placeholder.inspect}" do
        expect(output_for([{ key: 'collection', value: placeholder }])).to eq('')
      end
    end

    it 'keeps real values that only look similar' do
      output = output_for(
        [
          { key: 'collection', value: 'Brakteaty' },
          { key: 'color', value: 'brązowy' },
          { key: 'themes', value: 'testament' }
        ]
      )

      expect(output).to eq(
        '<c:collection>Brakteaty</c:collection><c:color>Brązowy</c:color><c:themes>Testament</c:themes>'
      )
    end

    it 'drops only the placeholder from a multi-value attribute' do
      expect(output_for([{ key: 'style', value: 'elegancki, brak, -' }])).to eq('<c:style>Elegancki</c:style>')
      expect(output_for([{ key: 'style', value: 'brak, elegancki' }])).to eq('<c:style>Elegancki</c:style>')
    end
  end

  describe 'additional category from tags' do
    def attributes_for(product)
      service.instance_variable_set(:@metafields_with_keys, service.send(:fetch_metafield_properties, [product]))
      xml = Builder::XmlMarkup.new
      service.send(:attributes_xml, xml, product)
      xml.target!
    end

    it 'sends bestsellery and nowości tags as g:additional_category' do
      product = create(:product, tag_list: %w[bestsellery nowości])

      expect(attributes_for(product)).to eq(
        '<g:additional_category>Bestsellery</g:additional_category>' \
        '<g:additional_category>Nowości</g:additional_category>'
      )
    end

    it 'matches the tags regardless of case' do
      product = create(:product, tag_list: %w[Bestsellery NOWOŚCI])

      expect(attributes_for(product)).to eq(
        '<g:additional_category>Bestsellery</g:additional_category>' \
        '<g:additional_category>Nowości</g:additional_category>'
      )
    end

    it 'ignores other tags without a key' do
      product = create(:product, tag_list: %w[promocja wyprzedaz])

      expect(attributes_for(product)).to eq('')
    end

    it 'ignores tags of other taggable records sharing the product id' do
      product = create(:product)
      tag = ActsAsTaggableOn::Tag.find_or_create_by!(name: 'bestsellery')
      ActsAsTaggableOn::Tagging.insert!(
        { tag_id: tag.id, taggable_type: 'Spree::Order', taggable_id: product.id, context: 'tags', created_at: Time.current }
      )

      expect(attributes_for(product)).to eq('')
    end
  end

  describe 'subtype' do
    def attributes_for(product)
      service.instance_variable_set(:@metafields_with_keys, service.send(:fetch_metafield_properties, [product]))
      xml = Builder::XmlMarkup.new
      service.send(:attributes_xml, xml, product)
      xml.target!
    end

    it 'sends every subtype_* tag as c:subcategory' do
      product = create(:product, tag_list: %w[subtype_rings/wielokamieniowy subtype_earrings/sztyfty subtype/klasyczny])

      expect(attributes_for(product)).to eq(
        '<c:subcategory>Wielokamieniowy</c:subcategory><c:subcategory>Sztyfty</c:subcategory>' \
        '<c:subcategory>Klasyczny</c:subcategory>'
      )
    end

    it 'matches Subtype_ keys regardless of case' do
      product = create(:product, tag_list: %w[Subtype_rings/sygnet SUBTYPE_earrings/kółka])

      expect(attributes_for(product)).to eq(
        '<c:subcategory>Sygnet</c:subcategory><c:subcategory>Kółka</c:subcategory>'
      )
    end

    it 'sends a value coming both as a subtype and as a subcategory once' do
      product = create(:product, tag_list: %w[subtype_rings/sygnet subcategory/Sygnet])

      expect(attributes_for(product)).to eq('<c:subcategory>Sygnet</c:subcategory>')
    end

    it 'sends subtypes stored as metafields as c:subcategory' do
      service.instance_variable_set(
        :@metafields_with_keys,
        { 1 => [{ key: 'subtype_rings', value: 'obrączka' }, { key: 'subtype_necklaces', value: 'celebrytka' }] }
      )
      xml = Builder::XmlMarkup.new
      product = instance_double(Spree::Product, id: 1)

      service.send(:attributes_xml, xml, product)

      expect(xml.target!).to eq('<c:subcategory>Obrączka</c:subcategory><c:subcategory>Celebrytka</c:subcategory>')
    end

    it 'skips subtype placeholders' do
      product = create(:product, tag_list: %w[subtype_rings/brak subtype_rings/nil])

      expect(attributes_for(product)).to eq('')
    end
  end

  describe 'engraver format' do
    def metafields_output(key, value)
      service.instance_variable_set(:@metafields_with_keys, { 1 => [{ key: key, value: value }] })
      xml = Builder::XmlMarkup.new
      service.send(:attributes_xml, xml, instance_double(Spree::Product, id: 1))
      xml.target!
    end

    it 'always sends engraver as lowercase true/false' do
      expect(metafields_output('possible_engraver', 'False')).to eq('<c:engraver>false</c:engraver>')
      expect(metafields_output('possible_engraver', 'TRUE')).to eq('<c:engraver>true</c:engraver>')
      expect(metafields_output('possible_engraver', '0')).to eq('<c:engraver>false</c:engraver>')
      expect(metafields_output('possible_engraver', '1')).to eq('<c:engraver>true</c:engraver>')
    end

    it 'keeps true/false from tags instead of casting them to 1/0' do
      product = create(:product, tag_list: ['possible_engraver/False'])

      attributes = service.send(:fetch_metafield_properties, [product]).fetch(product.id)

      expect(attributes).to include({ key: 'possible_engraver', value: 'False' })
      expect(metafields_output('possible_engraver', 'False')).to eq('<c:engraver>false</c:engraver>')
    end
  end

  describe 'duplicated attributes' do
    # Data taken from the BS25008-BB019-SKNCRW-000 item reported by Synerise
    let(:metafields_and_tags) do
      [
        { key: 'completion_days', value: '3' },
        { key: 'ores', value: 'srebro, srebro 925' },
        { key: 'for_whom', value: 'dla niej' },
        { key: 'themes', value: 'basic' },
        { key: 'finish', value: 'rodowane białe' },
        { key: 'possible_engraver', value: 'False' },
        { key: 'occasion', value: 'na prezent, urodziny' },
        { key: 'style', value: 'elegancki, klasyczny' },
        { key: 'stones', value: 'szkło, cyrkonia' },
        # the same attributes again, coming from tags
        { key: 'style', value: 'Elegancki' },
        { key: 'style', value: 'Klasyczny' },
        { key: 'stones', value: 'Szkło' },
        { key: 'stones', value: 'Cyrkonia' },
        { key: 'simple_type', value: 'bransoletki' },
        { key: 'simple_type', value: 'Bransoletki' },
        { key: 'possible_engraver', value: 'false' },
        { key: 'themes', value: 'Basic' },
        { key: 'finish', value: 'Rodowane białe' },
        { key: 'for_whom', value: 'Dla niej' },
        { key: 'occasion', value: 'Na prezent' },
        { key: 'occasion', value: 'Urodziny' },
        { key: 'stones_color', value: 'niebieski / swiss blue' },
        { key: 'stones_color', value: 'bezbarwny' }
      ]
    end
    let(:product) { instance_double(Spree::Product, id: 1) }

    def tags_output
      service.instance_variable_set(:@metafields_with_keys, { 1 => metafields_and_tags })
      xml = Builder::XmlMarkup.new
      service.send(:attributes_xml, xml, product)
      xml.target!.scan(%r{<([^/>]+)>([^<]*)</}).map { |tag, value| "#{tag}=#{value}" }
    end

    it 'sends every attribute value only once' do
      output = tags_output

      expect(output).to eq(output.uniq)
      expect(output).to contain_exactly(
        'c:completion_days=3',
        'c:metal=Srebro', 'c:metal=Srebro 925',
        'c:for_whom=Dla niej',
        'c:themes=Basic',
        'c:finish=Rodowane białe',
        'c:engraver=false',
        'c:occasion=Na prezent', 'c:occasion=Urodziny',
        'c:style=Elegancki', 'c:style=Klasyczny',
        'c:stones=Szkło', 'c:stones=Cyrkonia',
        'g:product_type=Bransoletki',
        'c:stones_color=Niebieski / swiss blue', 'c:stones_color=Bezbarwny'
      )
    end
  end

  describe 'one item per variant sku' do
    let(:store) { instance_double(Spree::Store, id: 1, storefront_url: 'https://verona.pl') }
    let(:price) { instance_double(Spree::Price, amount: 100, compare_at_price: nil) }
    let(:product) do
      instance_double(
        Spree::Product, id: 2, sku: 'PK12345-ZK000-000000-000', name: 'Pierścionek', description: 'Opis',
                        slug: 'pierscionek'
      )
    end

    def option_value(type, name)
      instance_double(Spree::OptionValue, name: name, option_type: instance_double(Spree::OptionType, name: type))
    end

    def build_variant(sku:, size: nil, on_hand: 1)
      instance_double(
        Spree::Variant,
        id: 600 + size.to_i,
        sku: sku,
        option_values: [option_value('color', 'Złoty'), (option_value('size', size) if size)].compact,
        in_stock?: on_hand.positive?,
        total_on_hand: on_hand,
        price_in: price,
        height: nil,
        width: nil,
        depth: nil
      )
    end

    def variant_xml_output(variant, stock_variants = [variant])
      xml = Builder::XmlMarkup.new
      service.send(:variant_xml, xml, variant, product, 'PLN', stock_variants)
      xml.target!
    end

    before do
      service.instance_variable_set(:@store, store)
      service.instance_variable_set(:@locale, 'pl')
      # An empty batch: loaded, holding nothing, so no read falls back to a query.
      service.instance_variable_set(:@feed_metafields, {})
    end

    it 'sends the variant sku as both g:id and g:sku' do
      output = variant_xml_output(build_variant(sku: 'PK12345-ZK019-000000-000', size: '19'))

      expect(output).to include(
        '<g:id>PK12345-ZK019-000000-000</g:id>',
        '<g:sku>PK12345-ZK019-000000-000</g:sku>',
        '<c:variant_id>619</c:variant_id>'
      )
    end

    it 'sends variants sharing one sku once, preferring the one in stock' do
      out_of_stock = build_variant(sku: 'PK12345', size: '12', on_hand: 0)
      in_stock = build_variant(sku: 'PK12345', size: '13', on_hand: 2)
      other = build_variant(sku: 'PK67890', size: '14')

      expect(service.send(:variants_to_feed, [out_of_stock, in_stock, other])).to eq([in_stock, other])
    end

    it 'takes availability and quantity from the stock of every variant sharing the sku' do
      sold_out = build_variant(sku: 'PK12345', size: '12', on_hand: 0)
      in_stock = build_variant(sku: 'PK12345', size: '13', on_hand: 2)

      expect(variant_xml_output(sold_out, [sold_out, in_stock])).to include(
        '<g:availability>in_stock</g:availability>',
        '<c:quantity>2</c:quantity>'
      )
    end

    it 'is out of stock when no variant has stock entries, even when inventory is not tracked' do
      variant = build_variant(sku: 'PK12345', size: '12')
      allow(variant).to receive_messages(total_on_hand: BigDecimal::INFINITY, in_stock?: true, stock_items: [])

      expect(variant_xml_output(variant)).to include(
        '<g:availability>out_of_stock</g:availability>',
        '<c:quantity>0</c:quantity>'
      )
    end
  end

  describe 'product items' do
    let(:store) { Spree::Store.default || create(:store) }
    let(:product) { create(:product, sku: 'PK12345-ZK000-000000-000', price: 100) }

    def feed_for(product)
      service.instance_variable_set(:@store, store)
      service.instance_variable_set(:@locale, 'en')
      service.instance_variable_set(:@metafields_with_keys, {})
      xml = Builder::XmlMarkup.new
      service.send(:product_body, product, 'USD', xml)
      xml.target!
    end

    it 'never sends the virtual master sku of a product with variants' do
      create(:variant, product: product, sku: 'PK12345-ZK012-000000-000', price: 100)
      create(:variant, product: product, sku: 'PK12345-ZK013-000000-000', price: 100)

      ids = feed_for(product.reload).scan(%r{<g:id>([^<]*)</g:id>}).flatten

      expect(ids).to contain_exactly('PK12345-ZK012-000000-000', 'PK12345-ZK013-000000-000')
    end

    it 'sends nothing instead of the master when no variant has a price' do
      variant = create(:variant, product: product, sku: 'PK12345-ZK012-000000-000')
      variant.prices.delete_all

      expect(feed_for(product.reload)).to eq('')
    end

    it 'sends the master of a product without variants' do
      ids = feed_for(product).scan(%r{<g:id>([^<]*)</g:id>}).flatten

      expect(ids).to eq(['PK12345-ZK000-000000-000'])
    end
  end

  describe 'completion days' do
    let(:store) { Spree::Store.default || create(:store) }
    let(:product) { create(:product, sku: 'PK12345-ZK000-000000-000', price: 100) }

    def create_variant_metafield(variant, key, value)
      definition = Spree::MetafieldDefinition.find_or_create_by!(
        resource_type: 'Spree::Variant', namespace: 'variant', key: key
      ) do |record|
        record.name = key.titleize
        record.metafield_type = 'Spree::Metafields::ShortText'
        record.display_on = 'both'
      end
      Spree::Metafields::ShortText.create!(resource: variant, metafield_definition: definition, value: value)
    end

    # { g:id => [c:completion_days, ...] } for every item of the product
    def completion_days_by_item(product, product_attributes = [])
      service.instance_variable_set(:@store, store)
      service.instance_variable_set(:@locale, 'en')
      service.instance_variable_set(:@metafields_with_keys, { product.id => product_attributes })
      service.instance_variable_set(:@feed_metafields, service.send(:fetch_feed_metafields, [product]))
      xml = Builder::XmlMarkup.new
      service.send(:product_body, product, 'USD', xml)

      xml.target!.scan(%r{<item>.*?</item>}m).to_h do |item|
        [item[%r{<g:id>([^<]*)</g:id>}, 1], item.scan(%r{<c:completion_days>([^<]*)</c:completion_days>}).flatten]
      end
    end

    it 'sends the completion days of each variant, falling back to the product value' do
      with_own_days = create(:variant, product: product, sku: 'PK12345-ZK012-000000-000', price: 100)
      create(:variant, product: product, sku: 'PK12345-ZK013-000000-000', price: 100)
      create_variant_metafield(with_own_days, 'days_completion_time', '5')

      expect(completion_days_by_item(product.reload, [{ key: 'completion_days', value: '3' }])).to eq(
        'PK12345-ZK012-000000-000' => ['5'],
        'PK12345-ZK013-000000-000' => ['3']
      )
    end

    it 'sends the completion days of the master for a product without variants' do
      create_variant_metafield(product.master, 'days_completion_time', '10')

      expect(completion_days_by_item(product.reload)).to eq('PK12345-ZK000-000000-000' => ['10'])
    end

    it 'skips a placeholder completion days value of a variant' do
      variant = create(:variant, product: product, sku: 'PK12345-ZK012-000000-000', price: 100)
      create_variant_metafield(variant, 'days_completion_time', 'brak')

      expect(completion_days_by_item(product.reload, [{ key: 'completion_days', value: '3' }])).to eq(
        'PK12345-ZK012-000000-000' => ['3']
      )
    end
  end

  describe 'additional categories from taxons' do
    let(:taxonomy) { create(:taxonomy, name: 'Kategorie') }
    let(:rings) { create(:taxon, name: 'Pierścionki', taxonomy: taxonomy, parent: taxonomy.root) }
    let(:engagement) { create(:taxon, name: 'Zaręczynowe', taxonomy: taxonomy, parent: rings) }
    let(:bestsellers) { create(:taxon, name: 'Bestsellery', taxonomy: taxonomy, parent: taxonomy.root) }

    def categories_for(product)
      service.instance_variable_set(:@metafields_with_keys, service.send(:fetch_metafield_properties, [product]))
      xml = Builder::XmlMarkup.new
      service.send(:attributes_xml, xml, product, service.send(:additional_category_pairs, product))
      xml.target!.scan(%r{<g:additional_category>([^<]*)</g:additional_category>}).flatten
    end

    it 'sends the name of every taxon and its parents, without the taxonomy root' do
      product = create(:product, taxons: [engagement, bestsellers])

      expect(categories_for(product)).to contain_exactly('Pierścionki', 'Zaręczynowe', 'Bestsellery')
    end

    it 'sends a category coming from both a tag and a taxon once' do
      product = create(:product, taxons: [bestsellers], tag_list: %w[bestsellery])

      expect(categories_for(product)).to eq(['Bestsellery'])
    end

    it 'no longer sends g:additional_product_type' do
      product = create(:product, taxons: [engagement])
      xml = Builder::XmlMarkup.new
      service.instance_variable_set(:@metafields_with_keys, {})

      service.send(:attributes_xml, xml, product, service.send(:additional_category_pairs, product))

      expect(xml.target!).not_to include('additional_product_type')
    end
  end

  describe 'channel description' do
    it 'shows the feed code version for pl' do
      allow(service).to receive(:gem_revision).and_return('abc1234')

      expect(service.send(:translate_description, 'pl')).to eq("spree_feeds #{SpreeFeeds::VERSION} abc1234")
    end

    it 'keeps the existing descriptions for other locales' do
      expect(service.send(:translate_description, 'en')).to start_with('Find out about new products first!')
    end

    it 'reads the revision from a bundler git checkout directory' do
      spec = instance_double(Gem::Specification, full_gem_path: '/gems/bundler/gems/spree_feeds-fd742a6b1c2d')
      allow(Gem).to receive(:loaded_specs).and_return({ 'spree_feeds' => spec })

      expect(service.send(:gem_revision)).to eq('fd742a6')
    end

    it 'reads the revision from git for a local checkout' do
      head = `git -C #{SpreeFeeds::Engine.root} rev-parse --short=7 HEAD`.strip

      expect(service.send(:gem_revision)).to eq(head)
    end
  end

  describe 'price fields' do
    let(:product) { instance_double(Spree::Product) }
    let(:price) do
      instance_double(
        Spree::Price,
        amount: 100,
        compare_at_price: 150,
        variant_id: 7
      )
    end

    before do
      service.instance_variable_set(:@promotion_ids, [])
      service.instance_variable_set(:@feed_metafields, feed_metafields)
    end

    context 'without an omnibus price' do
      let(:feed_metafields) { {} }

      it 'does not generate an empty omnibus price tag' do
        xml = Builder::XmlMarkup.new

        service.send(:price_tags_xml, xml, price, product, 'PLN')

        expect(xml.target!).to eq(
          '<g:price>150 PLN</g:price><g:sale_price>100 PLN</g:sale_price>'
        )
      end
    end

    context 'with an omnibus price' do
      let(:feed_metafields) { { ['Spree::Variant', 7] => { 'pim.omnibus_directive_price' => '120' } } }

      it 'generates the omnibus price tag' do
        xml = Builder::XmlMarkup.new

        service.send(:price_tags_xml, xml, price, product, 'PLN')

        expect(xml.target!).to include('<c:omnibus_price>120 PLN</c:omnibus_price>')
      end
    end
  end

  # Reported by Synerise: c:metal carried the metal colour, and every stone weight of one model
  # (Julietta PZ01321-BB000-DIW000-D25/-D14/-D10) had its own g:item_group_id.
  describe 'metal and item group' do
    let(:store) { Spree::Store.default || create(:store) }

    def create_product_metafield(product, namespace, key, value)
      definition = Spree::MetafieldDefinition.find_or_create_by!(
        resource_type: 'Spree::Product', namespace: namespace, key: key
      ) do |record|
        record.name = key.titleize
        record.metafield_type = 'Spree::Metafields::ShortText'
        record.display_on = 'both'
      end
      Spree::Metafields::ShortText.create!(resource: product, metafield_definition: definition, value: value)
    end

    # { g:id => { tag => [values] } } for every item of the product
    def items_for(product, product_attributes = [])
      service.instance_variable_set(:@store, store)
      service.instance_variable_set(:@locale, 'en')
      service.instance_variable_set(:@metafields_with_keys, { product.id => product_attributes })
      service.instance_variable_set(:@feed_metafields, service.send(:fetch_feed_metafields, [product]))
      xml = Builder::XmlMarkup.new
      service.send(:product_body, product, 'USD', xml)

      xml.target!.scan(%r{<item>.*?</item>}m).to_h do |item|
        tags = item.scan(%r{<([gc]:[a-z_]+)>([^<]*)</}).group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
        [item[%r{<g:id>([^<]*)</g:id>}, 1], tags]
      end
    end

    # Reported by Synerise: KZ17422-Z0000-CRW000-000 had c:metal "żółty" (the metal colour).
    it 'sends the metal from ore and leaves the metal colour out' do
      product = create(:product, sku: 'KZ17422-Z0000-CRW000-000', price: 100)
      attributes = [
        { key: 'ore', value: 'Złoto 585' },
        { key: 'ore', value: 'złoto 585' },
        { key: 'ore_color', value: 'żółty' },
        { key: 'ores', value: 'nil' }
      ]

      expect(items_for(product, attributes).dig('KZ17422-Z0000-CRW000-000', 'c:metal')).to eq(['Złoto 585'])
    end

    it 'groups every stone weight of a model under the master SKU from PIM' do
      skus = %w[PZ01321-BB000-DIW000-D25 PZ01321-BB000-DIW000-D14]
      products = skus.map do |sku|
        product = create(:product, sku: sku, price: 100)
        create(:variant, product: product, sku: sku.sub('BB000', 'BB012'), price: 100)
        create_product_metafield(product, 'pim', 'stone_group_sku', 'PZ01321-BB000-DIW000-000')
        product.reload
      end

      group_ids = products.flat_map { |product| items_for(product).values.flat_map { |tags| tags['g:item_group_id'] } }

      expect(group_ids).to eq(%w[PZ01321-BB000-DIW000-000 PZ01321-BB000-DIW000-000])
    end

    it 'groups a product without variants under the master SKU from PIM too' do
      product = create(:product, sku: 'KZ17422-Z0000-CRW000-D10', price: 100)
      create_product_metafield(product, 'pim', 'stone_group_sku', 'KZ17422-Z0000-CRW000-000')

      expect(items_for(product.reload).dig('KZ17422-Z0000-CRW000-D10', 'g:item_group_id'))
        .to eq(['KZ17422-Z0000-CRW000-000'])
    end

    it 'falls back to the product SKU without a master SKU from PIM' do
      product = create(:product, sku: 'PK12345-ZK000-000000-000', price: 100)
      create(:variant, product: product, sku: 'PK12345-ZK012-000000-000', price: 100)

      expect(items_for(product.reload).dig('PK12345-ZK012-000000-000', 'g:item_group_id'))
        .to eq(['PK12345-ZK000-000000-000'])
    end
  end
end
