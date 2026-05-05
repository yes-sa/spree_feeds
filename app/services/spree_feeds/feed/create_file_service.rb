module SpreeFeeds
  module Feed
    class CreateFileService
      def initialize(xml, feed_name, filepath)
        @filepath = filepath
        @feed_name = feed_name
        @xml = xml
      end

      def call
        create_dir
        file = File.new("./tmp/#{@filepath}", 'w')
        file.sync = true
        file.write(@xml)
        file.close
      end

      private

      def create_dir
        dir = Rails.root.join("tmp/#{@feed_name}")
        FileUtils.mkdir_p(dir)
      end
    end
  end
end
