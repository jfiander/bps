# frozen_string_literal: true

# This file is copied to spec/ when you run 'rails generate rspec:install'
require 'spec_helper'
ENV['RAILS_ENV'] ||= 'test'
require File.expand_path('../config/environment', __dir__)
# Prevent database truncation if the environment is production
abort('The Rails environment is running in production mode!') if Rails.env.production?
require 'rspec/rails'
require 'capybara-screenshot/rspec'
require 'factory_bot'
# Add additional requires below this line. Rails is not loaded until this point!

include ApplicationHelper
include BridgeHelper
include CalendarHelper
include DateHelper
include EventsHelper
include MarkdownHelper
include NavigationHelper
include RegistrationHelper
include ViewHelper

# Requires supporting ruby files with custom matchers and macros, etc, in
# spec/support/ and its subdirectories. Files matching `spec/**/*_spec.rb` are
# run as spec files by default. This means that files in spec/support that end
# in _spec.rb will both be required and run as specs, causing the specs to be
# run twice. It is recommended that you do not name files matching this glob to
# end with _spec.rb. You can configure this pattern with the --pattern
# option on the command line or in ~/.rspec, .rspec or `.rspec-local`.
#
# The following line is provided for convenience purposes. It has the downside
# of increasing the boot-up time by auto-requiring all files in the support
# directory. Alternatively, in the individual `*_spec.rb` files, manually
# require only the support files necessary.
#
# Dir[Rails.root.join('spec/support/**/*.rb')].each { |f| require f }

# Checks for pending migrations and applies them before tests are run.
# If you are not using ActiveRecord, you can remove this line.
ActiveRecord::Migration.maintain_test_schema!

require_relative('aws_stub_responses')
require_relative('features/support/capybara_configuration')
require_relative('features/support/capybara_chrome_reset')

# Stub BPS::SMS#create_topic for specs. Reference the constant first so
# zeitwerk loads the real class before we reopen it — under zeitwerk,
# `class BPS::SMS` (reopening a not-yet-loaded class) creates a fresh
# stub class without triggering autoload of the real definition.
BPS::SMS # rubocop:disable Lint/Void

module BPS
  class SMS
    def create_topic(*, **)
      MockTopicResponse.new(SecureRandom.hex(16))
    end

    MockTopicResponse = Struct.new(:topic_arn)
  end
end

RSpec.configure do |config|
  # Remove this line if you're not using ActiveRecord or ActiveRecord fixtures
  config.fixture_paths = [Rails.root.join('spec/fixtures')]

  config.include Devise::Test::ControllerHelpers, type: :controller
  config.include Devise::Test::IntegrationHelpers, type: :request
  config.include Devise::Test::IntegrationHelpers, type: :feature
  config.include FactoryBot::Syntax::Methods

  config.fuubar_progress_bar_options = {
    progress_mark: ' ', remainder_mark: "\u{FF65}", title: 'Specs Run', autofinish: true,
    format: "  Elapsed %a (%R/sec) %E | %b\u{15E7}%i | %c/%C (%J%%) %t"
  }

  # If you're not using ActiveRecord, or you'd prefer not to run each of your
  # examples within a transaction, remove the following line or assign false
  # instead of true.
  config.use_transactional_fixtures = true

  # RSpec Rails can automatically mix in different behaviours to your tests
  # based on their file location, for example enabling you to call `get` and
  # `post` in specs under `spec/controllers`.
  #
  # You can disable this behaviour by removing the line below, and instead
  # explicitly tag your specs with their type, e.g.:
  #
  #     RSpec.describe UsersController, :type => :controller do
  #       # ...
  #     end
  #
  # The different available types are documented in the features, such as in
  # https://relishapp.com/rspec/rspec-rails/docs
  config.infer_spec_type_from_file_location!

  # Feature specs drive the real pages in a browser (CapybaraConfiguration), as in the usps repos.
  config.define_derived_metadata(file_path: %r{spec/features/}) { |metadata| metadata[:js] = true }
  config.before(:all, :js) { Capybara.current_driver = Capybara.javascript_driver }
  config.after(:all, :js) { Capybara.use_default_driver }

  # The browser gets the real CSRF token flow: the test environment otherwise turns protection off,
  # and Rails then leaves the csrf meta tag out of the page.
  config.around(:each, :js) do |example|
    ActionController::Base.allow_forgery_protection = true
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  # Filter lines from Rails gems in backtraces.
  config.filter_rails_from_backtrace!

  # The Application::RateLimit concern persists per-namespace counters in
  # tmp/rate_limits/*.log. Clear them at suite start so back-to-back spec
  # runs within the rate-limit window don't tip over the limit.
  config.before(:suite) do
    FileUtils.rm_rf(Rails.root.join('tmp/rate_limits'))
  end
  # arbitrary gems may also be filtered via:
  # config.filter_gems_from_backtrace("gem name")
end
