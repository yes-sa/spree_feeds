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

  def set_legacy_metadata(resource, hash)
    resource.update_column(:public_metadata, hash)
    resource.reload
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

    # The host application may not have run its backfill yet, and YesJewellery
    # never will.
    it 'falls back to the legacy public_metadata images' do
      set_legacy_metadata(product, 'images' => images)

      expect(service.send(:image_url, product, 0)).to eq('https://cdn.example.com/one.jpg')
    end

    it 'prefers the metafield over the legacy column' do
      set_legacy_metadata(product, 'images' => [{ 'url' => 'https://cdn.example.com/legacy.jpg' }])
      set_images(product, images)

      expect(service.send(:image_url, product.reload, 0)).to eq('https://cdn.example.com/one.jpg')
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

    it 'falls back to the legacy public_metadata key' do
      set_legacy_metadata(variant, 'days_completion_time' => 7)

      expect(service.send(:completion_time, variant)).to eq(7)
    end

    it 'is nil when neither source has a value' do
      expect(service.send(:completion_time, variant)).to be_nil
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
