# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Checkout page', type: :request do
  before { generic_seo_and_ao }

  let(:event) { create(:event, cost: 25) }
  let(:registration) { create(:registration, event:, email: 'payer@example.com') }
  let(:payment) { registration.payment }

  def sdk_script_pattern
    %r{js\.braintreegateway\.com/web/#{Regexp.escape(ENV.fetch('BRAINTREE_WEB_VERSION'))}/js/[a-z-]+\.min\.js}
  end

  it 'renders the Hosted Fields checkout with the pinned SDK', :aggregate_failures do
    get(pay_path(token: payment.token))

    expect(response.body).to include('id="card-number"', 'id="paypal-button"', 'id="apple-pay-button"')
    expect(response.body.scan(sdk_script_pattern).size).to eq(6)
    expect(response.body).not_to include('dropin.min.js')
  end

  it 'passes the server values as data attributes', :aggregate_failures do
    get(pay_path(token: payment.token))

    expect(response.body).to include('data-amount="25.00"', %(data-token="#{payment.token}"), 'data-can-vault="false"')
    expect(response.body).to include('data-client-token="')
  end

  it 'offers to save the method only to a signed-in member', :aggregate_failures do
    get(pay_path(token: payment.token))
    expect(response.body).not_to include('id="save-payment-method"')

    sign_in(create(:user))
    get(pay_path(token: payment.token))
    expect(response.body).to include('id="save-payment-method"', 'data-can-vault="true"')
  end

  it 'ignores the retired Drop-in switch', :aggregate_failures do
    get(pay_path(token: payment.token, checkout: 'dropin'))

    expect(response.body).to include('id="card-number"')
    expect(response.body).not_to include('dropin.min.js', 'id="dropin-container"')
  end
end
