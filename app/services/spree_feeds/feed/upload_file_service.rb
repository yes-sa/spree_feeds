module SpreeFeeds
  module Feed
    class UploadFileService
      def initialize(filepath)
        @filepath = filepath
      end

      def call
        file = File.open("./tmp/#{@filepath}", 'rb')
        if object_uploaded?(file)
          puts "Object '#{object_key}' uploaded to bucket '#{bucket_name}'."
        else
          puts "Object '#{object_key}' not uploaded to bucket '#{bucket_name}'."
        end
        file.close
      end

      private

      def bucket_name
        ENV['S3_PRODUCT_FEED_BUCKET']
      end

      def object_key
        if Rails.env.production?
          "feeds/#{@filepath}"
        else
          "feeds/#{Rails.env}/#{@filepath}"
        end
      end

      def s3_client
        Aws::S3::Client.new(
          region: ENV['S3_PRODUCT_FEED_AWS_REGION'],
          access_key_id: ENV['S3_PRODUCT_FEED_AWS_ACCESS_KEY_ID'],
          secret_access_key: ENV['S3_PRODUCT_FEED_AWS_SECRET_KEY']
        )
      end

      def object_uploaded?(file)
        response = s3_client.put_object(
          bucket: bucket_name,
          key: object_key,
          body: file,
          content_type: 'application/xml'
        )
        !!response.etag
      rescue StandardError => e
        puts "Error uploading object: #{e.message}"
        false
      end
    end
  end
end
