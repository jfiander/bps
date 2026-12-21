# frozen_string_literal: true

require 'rails_helper'

# Forgery protection is off in the test environment, so these examples turn it back on.
RSpec.describe 'Braintree checkout CSRF protection', type: :request do
  before { generic_seo_and_ao }

  around do |example|
    ActionController::Base.allow_forgery_protection = true
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  let(:event) { create(:event, cost: 25) }
  let(:registration) { create(:registration, event:, email: 'payer@example.com') }
  let(:payment) { registration.payment }

  def post_checkout(headers = {})
    params = { payment_method_nonce: 'fake-valid-nonce', token: payment.token, email: 'payer@example.com' }

    post(checkout_path, params:, headers:, as: :json)
  end

  def gateway_rejection
    transaction = instance_double(Braintree::Transaction, status: 'gateway_rejected')
    instance_double(Braintree::ErrorResult, success?: false, message: 'Gateway Rejected: fraud', errors: [],
                                            transaction:)
  end

  it 'rejects a JSON request without a token', :aggregate_failures do
    post_checkout

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body).to eq(
      'status' => 'failed', 'alert' => 'This page has expired.', 'error' => 'Please refresh the page and try again.'
    )
  end

  it 'redirects a page request without a token' do
    post(checkout_path, params: { payment_method_nonce: 'fake-valid-nonce', token: payment.token })

    expect(response).to redirect_to(root_path)
  end

  context 'with the token from the checkout page' do
    before do
      allow(Payment).to receive(:find_by).and_return(payment)
      allow(payment).to receive(:sale!).and_return(gateway_rejection)
    end

    it 'accepts the request', :aggregate_failures do
      get(pay_path(token: payment.token))
      post_checkout('X-CSRF-Token' => response.body[/name="csrf-token" content="([^"]+)"/, 1])

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body['alert']).to eq('There was a problem processing your payment.')
    end
  end
end
