require 'rails_helper'
require 'aws-sdk-s3'
require 'ostruct'
require 'active_support/string_inquirer'

# Shared context for non-production environment
RSpec.shared_context 'when non-production environment' do
  let(:env)    { ActiveSupport::StringInquirer.new('test') }
  let(:logger) { instance_double(Logger, info: nil) }

  before do
    allow(Rails).to receive_messages(env: env, logger: logger)
  end
end

# Shared context for production environment
RSpec.shared_context 'when production environment' do
  let(:env)    { ActiveSupport::StringInquirer.new('production') }
  let(:logger) { instance_double(Logger, info: nil) }

  before do
    allow(Rails).to receive_messages(env: env, logger: logger)
  end
end

RSpec.describe SpreeFeeds::Feed::UploadFileService do
  let(:filepath)    { 'feeds/meta/file.xml' }
  let(:bucket_name) { 'test-bucket' }
  let(:service)     { described_class.new(filepath) }
  let(:fake_file)   { instance_double(File, close: nil) }

  before do
    ENV['S3_PRODUCT_FEED_BUCKET'] = bucket_name
    allow(File).to receive(:open)
      .with("./tmp/#{filepath}", 'rb')
      .and_return(fake_file)
  end

  context 'when in a non-production environment' do
    include_context 'when non-production environment'

    context 'when upload is successful' do
      let(:s3_client) { instance_double(Aws::S3::Client) }

      before do
        allow(s3_client).to receive(:put_object)
          .and_return(OpenStruct.new(etag: '"etag"'))
        allow(service).to receive(:s3_client).and_return(s3_client)
      end

      it 'prints a success message and closes the file' do
        expected_key     = "feeds/test/#{filepath}"
        expected_message = "Object '#{expected_key}' uploaded to bucket '#{bucket_name}'."
        expect { service.call }.to output(/#{Regexp.escape(expected_message)}/).to_stdout
        expect(fake_file).to have_received(:close)
      end
    end

    context 'when upload is unsuccessful' do
      let(:s3_client) { instance_double(Aws::S3::Client) }

      before do
        allow(s3_client).to receive(:put_object)
          .and_return(OpenStruct.new(etag: nil))
        allow(service).to receive(:s3_client).and_return(s3_client)
      end

      it 'prints a failure message and closes the file' do
        expected_key     = "feeds/test/#{filepath}"
        expected_message = "Object '#{expected_key}' not uploaded to bucket '#{bucket_name}'."
        expect { service.call }.to output(/#{Regexp.escape(expected_message)}/).to_stdout
        expect(fake_file).to have_received(:close)
      end
    end

    context 'when an exception occurs during upload' do
      let(:s3_client) { instance_double(Aws::S3::Client) }

      before do
        allow(s3_client).to receive(:put_object)
          .and_raise(StandardError.new('error'))
        allow(service).to receive(:s3_client).and_return(s3_client)
      end

      it 'prints an error and failure message and closes the file' do
        expected_key     = "feeds/test/#{filepath}"
        expected_message = "Object '#{expected_key}' not uploaded to bucket '#{bucket_name}'."
        expect do
          service.call
        rescue StandardError
          nil
        end
          .to output(/Error uploading object: error.*\n#{Regexp.escape(expected_message)}/m).to_stdout
        expect(fake_file).to have_received(:close)
      end
    end
  end

  context 'when in a production environment' do
    include_context 'when production environment'

    it 'builds the correct object_key' do
      expect(service.send(:object_key)).to eq("feeds/#{filepath}")
    end

    context 'when upload is successful' do
      let(:s3_client) { instance_double(Aws::S3::Client) }

      before do
        allow(s3_client).to receive(:put_object)
          .and_return(OpenStruct.new(etag: '"etag"'))
        allow(service).to receive(:s3_client).and_return(s3_client)
      end

      it 'prints a success message and closes the file' do
        expected_key     = "feeds/#{filepath}"
        expected_message = "Object '#{expected_key}' uploaded to bucket '#{bucket_name}'."
        expect { service.call }.to output(/#{Regexp.escape(expected_message)}/).to_stdout
        expect(fake_file).to have_received(:close)
      end
    end
  end
end
