# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Checkout Content Security Policy', type: :request do
  before { generic_seo_and_ao }

  let(:registration) { create(:registration, event: create(:event, cost: 25), email: 'payer@example.com') }
  let(:header) { response.headers['Content-Security-Policy-Report-Only'] }

  def nonce_from(header) = header[/'nonce-([^']+)'/, 1]

  describe 'on the checkout pages' do
    it 'sends a report-only policy naming the Braintree hosts and a nonce', :aggregate_failures do
      get(pay_path(token: registration.payment.token))

      expect(header).to include(
        'js.braintreegateway.com', 'assets.braintreegateway.com', 'report-uri /csp-violation-report'
      )
      expect(header[/script-src [^;]*/]).to include("'nonce-", "'strict-dynamic'")
      expect(header[/script-src [^;]*/]).not_to include('unsafe-inline', 'unsafe-eval')
      expect(header).to match(/connect-src [^;]*ka-p\.fontawesome\.com/)
    end

    # Under strict-dynamic only nonced tags, and what they load, may run: the bundle, the six SDK
    # tags, the Font Awesome kit and our inline code all need it.
    it 'puts the nonce on every script tag', :aggregate_failures do
      get(pay_path(token: registration.payment.token))
      scripts = response.body.scan(/<script[^>]*>/)

      expect(scripts.size).to be >= 9
      expect(scripts).to all(include(%(nonce="#{nonce_from(header)}")))
    end

    it 'covers the membership application page' do
      assign_bridge_office(:treasurer, create(:user))
      application = create(:member_application, :with_primary)

      get(applied_path(token: application.payment.token))

      expect(header).to include('js.braintreegateway.com')
    end

    it 'covers the dues page' do
      sign_in(create(:user))

      get(dues_path)

      expect(header).to include('js.braintreegateway.com')
    end

    it 'leaves analytics off the checkout pages but not the rest of the site', :aggregate_failures do
      allow(BPS::Application).to receive(:deployed?).and_return(true)

      get(pay_path(token: registration.payment.token))
      expect(response.body).not_to include('googletagmanager.com')

      get(root_path)
      expect(response.body).to include('googletagmanager.com')
    end

    it 'carries no policy through the legacy Drop-in switch' do
      get(pay_path(token: registration.payment.token, checkout: 'dropin'))

      expect(header).to be_nil
    end
  end

  it 'sends no policy elsewhere' do
    get(root_path)

    expect(header).to be_nil
  end

  describe 'POST /csp-violation-report' do
    # The endpoint remembers each signature for an hour in Rails.cache, which outlives a spec run.
    before { Rails.cache.delete_matched('csp:*') }

    around do |example|
      ActionController::Base.allow_forgery_protection = true
      example.run
    ensure
      ActionController::Base.allow_forgery_protection = false
    end

    def report(blocked_uri, source_file: nil, directive: 'script-src')
      body = { 'violated-directive' => directive, 'blocked-uri' => blocked_uri, 'source-file' => source_file }

      post('/csp-violation-report', params: { 'csp-report' => body.compact }.to_json,
                                    headers: { 'CONTENT_TYPE' => 'application/csp-report' })
    end

    it "drops jQuery's inline-handler feature test from our own bundle" do
      expect(Bugsnag).not_to receive(:notify)

      report(
        'inline', source_file: 'https://assets.example/assets/application-0123abcd.js', directive: 'script-src-attr'
      )
    end

    it "drops the same test from development's debug bundle" do
      expect(Bugsnag).not_to receive(:notify)

      report(
        'inline', source_file: 'http://localhost/assets/application.debug-0123abcd.js', directive: 'script-src-attr'
      )
    end

    it 'still reports an inline handler that did not come from the bundle' do
      expect(Bugsnag).to receive(:notify).with(instance_of(BPS::CspViolation))

      report('inline', source_file: 'https://www.bpsd9.org/pay/abc', directive: 'script-src-attr')
    end

    # Each example uses its own host: the endpoint remembers a signature for an hour, in Rails.cache.
    def fresh_host = "https://#{SecureRandom.hex(6)}.example"

    it 'forwards a violation to Bugsnag without needing a CSRF token', :aggregate_failures do
      expect(Bugsnag).to receive(:notify).with(instance_of(BPS::CspViolation))

      report("#{fresh_host}/inject.js")

      expect(response).to have_http_status(:no_content)
    end

    it 'reports a directive and host once an hour, however many resources it blocks' do
      host = fresh_host
      expect(Bugsnag).to receive(:notify).once

      report("#{host}/icons/a.js?token=1")
      report("#{host}/icons/b.js?token=2")
    end

    it 'drops reports about browser extensions' do
      expect(Bugsnag).not_to receive(:notify)

      report('chrome-extension://abc/inject.js')
      report('https://www.paypal.com/sdk/js', source_file: 'moz-extension://xyz/content.js')
    end

    it 'ignores a body that is not a report' do
      expect(Bugsnag).not_to receive(:notify)

      post('/csp-violation-report', params: 'not json', headers: { 'CONTENT_TYPE' => 'application/csp-report' })

      expect(response).to have_http_status(:no_content)
    end
  end
end
