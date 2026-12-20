# frozen_string_literal: true

# Capybara 3.40 resets a Chrome session with `Storage.clearDataForOrigin` for the origin `*`, which
# Chrome 159 rejects as an invalid URL, so every system example failed in teardown. The sessions here
# are cookie-based, so clearing the cookies is enough. Drop this once a Capybara release handles it.
module CapybaraChromeReset
  def execute_cdp(cmd, params = {})
    return super unless cmd == 'Storage.clearDataForOrigin' && params[:origin] == '*'

    @browser.manage.delete_all_cookies
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(CapybaraChromeReset)
