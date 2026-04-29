require 'spree'
require 'spree_feeds/engine'
require 'spree_feeds/version'
require 'spree_feeds/configuration'

module SpreeFeeds
  mattr_accessor :queue

  def self.queue
    @@queue ||= Spree.queues.default
  end
end
