# frozen_string_literal: true

require 'rails_helper'

RSpec.describe SpreeFeeds::Feed::VeronaPl::BaseGenerateService do
  subject(:service) { described_class.new(store, 'pl') }

  let(:store) { Spree::Store.default.presence || create(:store) }
  let(:product) { create(:product, stores: [store]) }
  let(:images) do
    [
      { 'url' => 'https://cdn.example.com/one.jpg' },
      { 'url' => 'https://cdn.example.com/two.jpg', 'hover' => true }
    ]
  end

  def set_images(resource, value)
    create_metafield(resource, 'pim', 'images', 'Spree::Metafields::Json', value.to_json)
  end

  def set_completion_time(variant, value)
    create_metafield(variant, 'variant', 'days_completion_time', 'Spree::Metafields::ShortText', value.to_s)
  end

  def create_metafield(resource, namespace, key, type, value)
    definition = Spree::MetafieldDefinition.find_or_create_by!(
      resource_type: resource.class.base_class.name, namespace: namespace, key: key
    ) do |record|
      record.name = key.titleize
      record.metafield_type = type
      record.display_on = 'both'
    end

    type.constantize.create!(resource: resource, metafield_definition: definition, value: value)
  end

  describe '#image_url' do
    it 'reads the pim.images metafield' do
      set_images(product, images)

      expect(service.send(:image_url, product, 0)).to eq('https://cdn.example.com/one.jpg')
      expect(service.send(:image_url, product, 1)).to eq('https://cdn.example.com/two.jpg')
    end

    it 'returns nil past the end of the list' do
      set_images(product, images)

      expect(service.send(:image_url, product, 5)).to be_nil
    end

    it 'keeps the original positions, so an entry without a url does not shift the rest' do
      set_images(product, [{ 'alt' => 'no url' }] + images)

      expect(service.send(:image_url, product, 1)).to eq('https://cdn.example.com/one.jpg')
    end

    it 'is nil for a product without the metafield' do
      expect(service.send(:image_url, product, 0)).to be_nil
    end
  end

  describe '#gtin' do
    it 'reads the barcode column the PIM sync writes' do
      variant = create(:variant, product: product, barcode: '5901234123457')

      expect(service.send(:gtin, variant)).to eq('5901234123457')
    end
  end

  describe '#completion_time' do
    let(:variant) { create(:variant, product: product) }

    it 'reads the variant.days_completion_time metafield' do
      set_completion_time(variant, 5)

      expect(service.send(:completion_time, variant)).to eq('5')
    end

    it 'is nil without the metafield' do
      expect(service.send(:completion_time, variant)).to be_nil
    end
  end

  describe '#omnibus_price' do
    let(:variant) { create(:variant, product: product) }
    let(:price) { variant.prices.first }

    it 'reads the pim.omnibus_directive_price metafield of the price variant' do
      create_metafield(variant, 'pim', 'omnibus_directive_price', 'Spree::Metafields::Number', '120')

      expect(service.send(:omnibus_price, price).to_s).to eq('120')
    end

    it 'is nil without the metafield' do
      expect(service.send(:omnibus_price, price)).to be_nil
    end

    it 'is served from the batch without a query' do
      create_metafield(variant, 'pim', 'omnibus_directive_price', 'Spree::Metafields::Number', '120')
      service.instance_variable_set(:@feed_metafields, service.send(:fetch_feed_metafields, [product]))
      loaded_price = price

      queries = 0
      subscription = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
        queries += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION])
      end
      result = service.send(:omnibus_price, loaded_price)
      ActiveSupport::Notifications.unsubscribe(subscription)

      expect(result.to_s).to eq('120')
      expect(queries).to eq(0)
    end
  end

  # Product properties come from two sources at once: metafields (where PIM
  # writes now) and ActsAsTaggableOn tags. SyneriseService is used here because
  # the whitelist of property keys lives in the subclass.
  describe 'product properties' do
    subject(:service) { SpreeFeeds::Feed::VeronaPl::SyneriseService.new(store, 'pl') }

    def set_property(resource, namespace, key, value)
      create_metafield(resource, namespace, key, 'Spree::Metafields::ShortText', value)
    end

    def add_tag(resource, name)
      resource.tag_list.add(name)
      resource.save!
    end

    def properties_xml(product)
      service.instance_variable_set(
        :@metafields_with_keys, service.send(:fetch_metafield_properties, [product])
      )
      xml = Builder::XmlMarkup.new
      service.send(:attributes_xml, xml, product)
      xml.target!
    end

    def tag_count(xml, tag)
      xml.scan(tag).size
    end

    # Which XML tag a property lands in is remapped per key, and that mapping
    # has its own spec, so it is read from the service rather than hardcoded.
    def tag_for(key, value)
      xml_key = service.send(:default_mapping).fetch(key, "c:#{key}")

      "<#{xml_key}>#{value}</#{xml_key}>"
    end

    it 'keeps both sources when they carry different keys' do
      set_property(product, 'pim', 'themes', 'Basic')
      add_tag(product, 'color/zloty')

      xml = properties_xml(product.reload)

      expect(xml).to include(tag_for('themes', 'Basic'))
      expect(xml).to include(tag_for('color', 'Zloty'))
    end

    it 'emits a value held by both a metafield and a tag once' do
      set_property(product, 'pim', 'themes', 'Basic')
      add_tag(product, 'themes/basic')

      expect(tag_count(properties_xml(product.reload), tag_for('themes', 'Basic'))).to eq(1)
    end

    # The metafield holds the whole list, the tags hold its entries one by one.
    it 'emits each entry of a multi-value property once' do
      set_property(product, 'pim', 'themes', 'Basic, Classic')
      add_tag(product, 'themes/basic')

      xml = properties_xml(product.reload)

      expect(tag_count(xml, tag_for('themes', 'Basic'))).to eq(1)
      expect(xml).to include(tag_for('themes', 'Classic'))
    end

    it 'keeps every property of a product that also has unrelated tags' do
      set_property(product, 'pim', 'themes', 'Basic')
      set_property(product, 'pim', 'collection', 'Spring')
      add_tag(product, 'simple_type/pierscionek')

      xml = properties_xml(product.reload)

      expect(xml).to include(tag_for('themes', 'Basic'))
      expect(xml).to include(tag_for('collection', 'Spring'))
      expect(xml).to include(tag_for('simple_type', 'Pierscionek'))
    end

    # PIM writes one value to every definition that matches the key, so the same
    # key exists in several namespaces. That is treated as one property.
    it 'collapses a key that holds the same value in two namespaces' do
      set_property(product, 'pim', 'themes', 'Basic')
      set_property(product, 'pdp_details', 'themes', 'basic')

      expect(tag_count(properties_xml(product.reload), tag_for('themes', 'Basic'))).to eq(1)
    end

    it 'keeps both values when the namespaces disagree' do
      set_property(product, 'pim', 'themes', 'Basic')
      set_property(product, 'pdp_details', 'themes', 'Classic')

      xml = properties_xml(product.reload)

      expect(xml).to include(tag_for('themes', 'Basic'))
      expect(xml).to include(tag_for('themes', 'Classic'))
    end

    it 'puts metafields before tags, so a run is reproducible' do
      set_property(product, 'pim', 'themes', 'Basic')
      add_tag(product, 'color/zloty')

      properties = service.send(:fetch_metafield_properties, [product.reload])

      expect(properties[product.id]).to eq(
        [{ key: 'themes', value: 'Basic' }, { key: 'color', value: 'zloty' }]
      )
    end

    # Ids are per table, so an order id can equal a product id.
    it 'ignores tags of another taggable type with the same id' do
      order = create(:order, store: store)
      order.tag_list.add('color/zloty')
      order.save!

      expect(service.send(:tag_attributes, [order.id])).to eq({})
    end

    # The path the feed actually takes. It called a method that no longer
    # existed and no spec reached it, so the break only showed up at runtime.
    it 'reaches the emitter from product_body' do
      # The spec store sells in USD, and the feed only builds a priced product.
      product.master.prices.create!(currency: 'PLN', amount: 100)
      set_property(product, 'pim', 'collection', 'Spring')
      service.instance_variable_set(
        :@metafields_with_keys, service.send(:fetch_metafield_properties, [product.reload])
      )
      xml = Builder::XmlMarkup.new

      service.send(:product_body, product, 'PLN', xml)

      expect(xml.target!).to include(tag_for('collection', 'Spring'))
    end

    it 'keeps a tag value that contains slashes of its own' do
      add_tag(product, 'earring_clasp/zatrzask/walizki')

      expect(properties_xml(product.reload)).to include(tag_for('earring_clasp', 'Zatrzask/walizki'))
    end

    it 'drops a value whose whole string is invalid, comma or not' do
      set_property(product, 'pim', 'stones', '{:stone=>"x", :color=>"y"}')

      expect(properties_xml(product.reload)).to eq('')
    end

    # Only 'subtype' is whitelisted; the per-type keys become it after loading,
    # so the whitelist query must not drop them.
    it 'loads a per-type subtype metafield and sends it as c:subcategory' do
      set_property(product, 'pim', 'subtype_rings', 'obrączka')

      expect(properties_xml(product.reload)).to include('<c:subcategory>Obrączka</c:subcategory>')
    end

    it 'leaves out a key the feed does not whitelist' do
      set_property(product, 'pim', 'not_a_feed_key', 'Value')
      add_tag(product, 'not_a_tag_key/value')

      expect(properties_xml(product.reload)).to eq('')
    end
  end

  describe '#ensure_image_attached' do
    let(:with_image) { create(:variant, product: product) }
    let(:without_image) { create(:variant, product: product) }

    before { set_images(with_image, images) }

    it 'lends an image from a sibling variant for this run' do
      service.send(:ensure_image_attached, without_image, [with_image, without_image])

      expect(service.send(:image_url, without_image, 0)).to eq('https://cdn.example.com/one.jpg')
    end

    it 'does not write anything back to the variant' do
      expect do
        service.send(:ensure_image_attached, without_image, [with_image, without_image])
      end.not_to change { without_image.reload.attributes }

      expect(without_image.metafields.reload).to be_empty
    end

    it 'leaves a variant that already has an image alone' do
      service.send(:ensure_image_attached, with_image, [with_image])

      expect(service.send(:image_url, with_image, 0)).to eq('https://cdn.example.com/one.jpg')
    end
  end

  describe 'batch loading' do
    let(:variant) { create(:variant, product: product) }

    before do
      set_images(product, images)
      set_completion_time(variant, 3)
    end

    # The feed walks every product and variant in the store, so a read has to be
    # free once the batch has been loaded.
    it 'serves products and variants without querying again' do
      service.instance_variable_set(:@feed_metafields, service.send(:fetch_feed_metafields, [product]))

      queries = 0
      subscription = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
        queries += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION])
      end
      service.send(:image_url, product, 0)
      service.send(:completion_time, variant)
      ActiveSupport::Notifications.unsubscribe(subscription)

      expect(queries).to eq(0)
    end

    # The filter is a list of [namespace, key] pairs, not two independent column
    # filters: 'pim.days_completion_time' is not a pair the feed reads.
    it 'loads only the namespace and key pairs the feed asks for' do
      create_metafield(variant, 'pim', 'days_completion_time', 'Spree::Metafields::ShortText', '9')

      loaded = service.send(:fetch_feed_metafields, [product])

      expect(loaded[['Spree::Variant', variant.id]].keys).to contain_exactly('variant.days_completion_time')
    end

    it 'does not fall back to a query for a product that has no images' do
      other = create(:product, stores: [store])
      service.instance_variable_set(:@feed_metafields, service.send(:fetch_feed_metafields, [other]))

      queries = 0
      subscription = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
        queries += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION])
      end
      result = service.send(:image_url, other, 0)
      ActiveSupport::Notifications.unsubscribe(subscription)

      expect(result).to be_nil
      expect(queries).to eq(0)
    end
  end
end
