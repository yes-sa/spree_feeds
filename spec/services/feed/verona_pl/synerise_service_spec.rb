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
      expect(service.send(:invalid_property?, 'nil', 'collection')).to be(true)
      expect(service.send(:invalid_property?, 'value', 'unrelated')).to be(true)
    end
  end

  describe 'core Synerise fields' do
    let(:store) { instance_double(Spree::Store, id: 1, storefront_url: 'https://verona.pl') }
    let(:master) { instance_double(Spree::Variant, id: 3, public_metadata: {}) }
    let(:product) do
      instance_double(
        Spree::Product,
        id: 2,
        master: master,
        sku: 'AB12345',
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
      # An empty batch: loaded, holding nothing, so no read falls back to a query.
      service.instance_variable_set(:@feed_metafields, {})
    end

    it 'uses the g namespace for title, link and description' do
      xml = Builder::XmlMarkup.new

      service.send(:product_xml, product, xml, 'PLN')

      expect(xml.target!).to include('<g:title>', '<g:link>', '<g:description>')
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
        id: 4,
        sku: 'AB12345-14',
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
