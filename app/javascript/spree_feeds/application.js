import '@hotwired/turbo-rails'
import { Application } from '@hotwired/stimulus'

let application

if (typeof window.Stimulus === "undefined") {
  application = Application.start()
  application.debug = false
  window.Stimulus = application
} else {
  application = window.Stimulus
}

import SpreeFeedsController from 'spree_feeds/controllers/spree_feeds_controller' 

application.register('spree_feeds', SpreeFeedsController)