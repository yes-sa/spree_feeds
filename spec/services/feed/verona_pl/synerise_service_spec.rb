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
        'simple_type' => 'c:simple_type',
        'style' => 'c:style',
        'length' => 'c:length'
      )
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
        public_metadata: {},
        height: nil,
        width: nil,
        depth: nil
      )
    end
    let(:price) { instance_double(Spree::Price, amount: 100, compare_at_price: nil) }

    before do
      service.instance_variable_set(:@store, store)
      service.instance_variable_set(:@locale, 'pl')
    end

    it 'uses the g namespace for title, link and description' do
      xml = Builder::XmlMarkup.new

      service.send(:product_xml, product, xml, 'PLN')

      expect(xml.target!).to include('<g:title>', '<g:link>', '<g:description>')
    end

    it 'includes the master variant id for a product without variants' do
      xml = Builder::XmlMarkup.new

      service.send(:product_xml, product, xml, 'PLN')

      expect(xml.target!).to include('<c:variant_id>501</c:variant_id>')
    end

    it 'includes the product stock quantity' do
      xml = Builder::XmlMarkup.new

      service.send(:product_xml, product, xml, 'PLN')

      expect(xml.target!).to include('<g:quantity>12</g:quantity>')
    end

    it 'includes zero quantity for an out-of-stock product' do
      allow(product).to receive_messages(total_on_hand: 0, in_stock?: false)
      xml = Builder::XmlMarkup.new

      service.send(:product_xml, product, xml, 'PLN')

      expect(xml.target!).to include(
        '<g:availability>out_of_stock</g:availability>',
        '<g:quantity>0</g:quantity>'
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
        public_metadata: {},
        height: nil,
        width: nil,
        depth: nil
      )
      xml = Builder::XmlMarkup.new

      service.send(:variant_xml, xml, variant, product, 'PLN')

      expect(xml.target!).to include('<g:quantity>23</g:quantity>')
    end
  end

  describe 'placeholder values' do
    def output_for(metafields, public_metadata = {})
      service.instance_variable_set(:@metafields_with_keys, { 1 => metafields })
      xml = Builder::XmlMarkup.new
      service.send(:attributes_xml, xml, instance_double(Spree::Product, id: 1, public_metadata: public_metadata))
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
        '<c:collection>Brakteaty</c:collection><c:color>Brązowy</c:color><g:themes>Testament</g:themes>'
      )
    end

    it 'drops only the placeholder from a multi-value attribute' do
      expect(output_for([{ key: 'style', value: 'elegancki, brak, -' }])).to eq('<c:style>Elegancki</c:style>')
      expect(output_for([{ key: 'style', value: 'brak, elegancki' }])).to eq('<c:style>Elegancki</c:style>')
    end

    it 'drops placeholders from public metadata lists and stone hashes' do
      output = output_for(
        [],
        {
          'occasion' => ['Na prezent', 'brak danych'],
          'stones' => [{ 'stone' => 'Brak', 'color' => 'N/A' }, { 'stone' => 'Cyrkonia', 'color' => 'biały' }],
          'finish_color' => 'Bez wykończeń/brak danych'
        }
      )

      expect(output).to eq(
        '<c:occasion>Na prezent</c:occasion><c:stones>Cyrkonia</c:stones><c:stones_color>Biały</c:stones_color>'
      )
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

  describe 'engraver format' do
    def metafields_output(key, value)
      service.instance_variable_set(:@metafields_with_keys, { 1 => [{ key: key, value: value }] })
      xml = Builder::XmlMarkup.new
      service.send(:attributes_xml, xml, instance_double(Spree::Product, id: 1, public_metadata: {}))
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

    it 'sends false engraver stored as a boolean in public metadata' do
      product = instance_double(Spree::Product, id: 1, public_metadata: { 'possible_engraver' => false })
      service.instance_variable_set(:@metafields_with_keys, {})
      xml = Builder::XmlMarkup.new

      service.send(:attributes_xml, xml, product)

      expect(xml.target!).to eq('<c:engraver>false</c:engraver>')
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
    let(:public_metadata) do
      {
        'stones' => [
          { 'stone' => 'Szkło', 'color' => 'Niebieski / swiss blue', 'class' => 'Brak danych/ inny', 'weight' => '0.00ct' },
          { 'stone' => 'Cyrkonia', 'color' => 'Bezbarwny', 'class' => 'Brak danych/ inny', 'weight' => '0.00ct' }
        ]
      }
    end
    let(:product) { instance_double(Spree::Product, id: 1, public_metadata: public_metadata) }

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
        'g:metal=Srebro', 'g:metal=Srebro 925',
        'c:for_whom=Dla niej',
        'g:themes=Basic',
        'c:finish=Rodowane białe',
        'c:engraver=false',
        'c:occasion=Na prezent', 'c:occasion=Urodziny',
        'c:style=Elegancki', 'c:style=Klasyczny',
        'c:stones=Szkło', 'c:stones=Cyrkonia',
        'c:simple_type=Bransoletki',
        'c:stones_color=Niebieski / swiss blue', 'c:stones_color=Bezbarwny'
      )
    end

    it 'maps stone hashes to c:stones / c:stones_color and drops class and weight' do
      output = tags_output.join("\n")

      expect(output).not_to include('g:stone=', 'c:color=', 'c:class=', 'c:weight=')
    end
  end

  describe 'variant id with size' do
    let(:store) { instance_double(Spree::Store, id: 1, storefront_url: 'https://verona.pl') }
    let(:price) { instance_double(Spree::Price, amount: 100, compare_at_price: nil) }
    let(:product) do
      instance_double(Spree::Product, id: 2, name: 'Pierścionek', description: 'Opis', slug: 'pierscionek')
    end

    def option_value(type, name)
      instance_double(Spree::OptionValue, name: name, option_type: instance_double(Spree::OptionType, name: type))
    end

    def build_variant(sku:, size: nil, in_stock: true)
      instance_double(
        Spree::Variant,
        id: 600 + size.to_i,
        sku: sku,
        option_values: [option_value('color', 'Złoty'), (option_value('size', size) if size)].compact,
        in_stock?: in_stock,
        total_on_hand: 1,
        price_in: price,
        public_metadata: { 'images' => [{ 'url' => 'img.jpg' }] },
        height: nil,
        width: nil,
        depth: nil
      )
    end

    def variant_xml_output(variant)
      xml = Builder::XmlMarkup.new
      service.send(:variant_xml, xml, variant, product, 'PLN')
      xml.target!
    end

    before do
      service.instance_variable_set(:@store, store)
      service.instance_variable_set(:@locale, 'pl')
    end

    it 'builds g:id from sku and size' do
      output = variant_xml_output(build_variant(sku: 'PK12345-Z0000-000000-000', size: '19'))

      expect(output).to include(
        '<g:id>PK12345-Z0000-000000-000-19</g:id>',
        '<g:sku>PK12345-Z0000-000000-000</g:sku>',
        '<c:variant_id>619</c:variant_id>'
      )
    end

    it 'uses the sku alone as g:id when the variant has no size' do
      output = variant_xml_output(build_variant(sku: 'PK12345-Z0000-000000-000'))

      expect(output).to include('<g:id>PK12345-Z0000-000000-000</g:id>')
    end

    it 'keeps every size of variants sharing one sku' do
      variants = %w[12 13 14].map { |size| build_variant(sku: 'PK12345', size: size) }

      feed_variants = service.send(:variants_to_feed, variants)

      expect(feed_variants.map { |v| service.send(:feed_item_id, v) }).to eq(%w[PK12345-12 PK12345-13 PK12345-14])
    end

    it 'still collapses duplicates of the same sku and size, preferring the one in stock' do
      out_of_stock = build_variant(sku: 'PK12345', size: '12', in_stock: false)
      in_stock = build_variant(sku: 'PK12345', size: '12', in_stock: true)

      expect(service.send(:variants_to_feed, [out_of_stock, in_stock])).to eq([in_stock])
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
    let(:variant) { instance_double(Spree::Variant, public_metadata: public_metadata) }
    let(:price) do
      instance_double(
        Spree::Price,
        amount: 100,
        compare_at_price: 150,
        variant: variant
      )
    end

    before do
      service.instance_variable_set(:@promotion_ids, [])
    end

    context 'without an omnibus price' do
      let(:public_metadata) { {} }

      it 'does not generate an empty omnibus price tag' do
        xml = Builder::XmlMarkup.new

        service.send(:price_tags_xml, xml, price, product, 'PLN')

        expect(xml.target!).to eq(
          '<g:price>150 PLN</g:price><g:sale_price>100 PLN</g:sale_price>'
        )
      end
    end

    context 'with an omnibus price' do
      let(:public_metadata) { { 'omnibus_directive_price' => 120 } }

      it 'generates the omnibus price tag' do
        xml = Builder::XmlMarkup.new

        service.send(:price_tags_xml, xml, price, product, 'PLN')

        expect(xml.target!).to include('<g:omnibus_price>120 PLN</g:omnibus_price>')
      end
    end
  end
end
