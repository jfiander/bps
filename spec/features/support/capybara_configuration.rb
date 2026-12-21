# frozen_string_literal: true

require 'selenium-webdriver'

# Browser setup for the feature specs, after the pattern in the usps repos.
module CapybaraConfiguration
  # Selenium Manager would use any chromedriver on the PATH, even one that no longer matches the
  # installed Chrome; ignoring the PATH has it fetch and cache the driver Chrome wants. CI's runner
  # ships a matched pair already.
  ENV['SE_SKIP_DRIVER_IN_PATH'] = 'true' unless ENV['CI']

  Capybara::Screenshot.prune_strategy = :keep_last_run

  Capybara.server = :puma, { Silent: true }

  # localhost rather than 127.0.0.1: the Font Awesome kit's domain allowlist admits localhost and
  # refuses the loopback IP, and the checkout specs should see the kit load.
  Capybara.server_host = 'localhost'

  Capybara.javascript_driver = ENV['WATCH_CAPYBARA'] ? :chrome : :chrome_headless

  %i[chrome chrome_headless].each do |type|
    args = %w[window-size=1200,1000]
    args.push('headless=new', 'disable-gpu', 'disable-dev-shm-usage', 'no-sandbox') if type == :chrome_headless
    options = Selenium::WebDriver::Chrome::Options.new(args:)

    Capybara.register_driver(type) { |app| Capybara::Selenium::Driver.new(app, browser: :chrome, options:) }
    Capybara::Screenshot.register_driver(type) { |driver, path| driver.browser.save_screenshot(path) }
  end
end
