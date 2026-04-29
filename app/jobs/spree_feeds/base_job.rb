module SpreeFeeds
  class BaseJob < Spree::BaseJob
    queue_as SpreeFeeds.queue
  end
end
