# frozen_string_literal: true

require 'rails_helper'

# Characterizes the checkout as it behaves with Drop-in, before the JS SDK migration changes it.
# Examples marked "today" pin down behavior that later commits deliberately change.
RSpec.describe BraintreeController do
  before { generic_seo_and_ao }

  let(:event) { create(:event, cost: 25) }
  let(:registration) { create(:registration, event:, email: 'payer@example.com') }
  let(:payment) { registration.payment }
  let(:token) { payment.token }
  let(:user) { create(:user) }

  def disable_braintree
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('ENABLE_BRAINTREE').and_return('disabled')
  end

  describe 'GET index' do
    it 'renders the checkout with a client token', :aggregate_failures do
      get(:index, params: { token: })

      expect(response).to have_http_status(:ok)
      expect(assigns(:client_token)).to be_present
      expect(assigns(:transaction_amount)).to eq('$25.00')
    end

    it 'redirects when the payment is not found', :aggregate_failures do
      get(:index, params: { token: 'missing' })

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq('Payment not found.')
    end

    it 'redirects when there is no cost', :aggregate_failures do
      event.update(cost: nil)

      get(:index, params: { token: })

      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq('That has no cost.')
    end

    it 'redirects when the registration is past its payment cutoff', :aggregate_failures do
      event.update(advance_payment: true, cutoff_at: 1.hour.ago)

      get(:index, params: { token: })

      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq('That is not eligible to be paid.')
    end

    it 'redirects a paid payment with the already-paid notice', :aggregate_failures do
      payment.paid!('already-paid')

      get(:index, params: { token: })

      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq('That has already been paid.')
    end

    context 'when Braintree is disabled' do
      before { disable_braintree }

      it 'redirects an anonymous visitor', :aggregate_failures do
        get(:index, params: { token: })

        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq("We're sorry, but payments are not currently enabled.")
      end

      it 'redirects a signed-in member', :aggregate_failures do
        sign_in(user)

        get(:index, params: { token: })

        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq("We're sorry, but payments are not currently enabled.")
      end
    end
  end

  describe 'GET ask_to_pay' do
    it 'renders the checkout' do
      get(:ask_to_pay, params: { token: })

      expect(response).to have_http_status(:ok)
    end
  end

  describe 'GET set_promo' do
    it 'attaches a usable promo code and shows the discounted amount', :aggregate_failures do
      create(:promo_code, code: 'HALF', valid_at: 1.hour.ago, discount_type: 'percent', discount_amount: 50)

      get(:set_promo, params: { token:, code: 'HALF' })

      expect(response).to have_http_status(:ok)
      expect(payment.reload.promo_code.code).to eq('HALF')
      expect(assigns(:transaction_amount)).to eq('$12.50')
    end

    it 'creates an unusable promo code record from the GET without attaching it', :aggregate_failures do
      expect { get(:set_promo, params: { token:, code: 'UNKNOWN' }) }.to change(PromoCode, :count).by(1)

      expect(response).to have_http_status(:ok)
      expect(payment.reload.promo_code).to be_nil
    end
  end

  describe 'GET done' do
    it 'renders the confirmation' do
      get(:done, params: { token: })

      expect(response).to have_http_status(:ok)
    end

    it 'redirects when the payment belongs to something that cannot be paid', :aggregate_failures do
      other = create(:payment, parent: event)

      get(:done, params: { token: other.token })

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("Sorry – that isn't payable.")
    end
  end

  describe 'POST checkout' do
    def checkout(nonce, email: 'payer@example.com', token: self.token, **extra)
      post(:checkout, params: { payment_method_nonce: nonce, token:, email:, **extra }, as: :json)
    end

    def vaulted_methods = Payment.gateway.customer.find(user.reload.customer_id).payment_methods

    def nonce_for_vaulted_card
      customer_id = Payment.customer_id_for(user.id)
      card = Payment.gateway.payment_method.create(customer_id:, payment_method_nonce: 'fake-valid-visa-nonce')

      Payment.gateway.payment_method_nonce.create(card.payment_method.token).payment_method_nonce.nonce
    end

    def expect_failure(alert, error, status: :unprocessable_content, kind: 'failed')
      expect(response).to have_http_status(status)
      expect(response.parsed_body).to eq('status' => kind, 'alert' => alert, 'error' => error)
    end

    def stub_sale(&)
      allow(Payment).to receive(:find_by).and_return(payment)
      allow(payment).to receive(:sale!, &)
    end

    def gateway_rejection
      transaction = instance_double(Braintree::Transaction, status: 'gateway_rejected')
      instance_double(Braintree::ErrorResult, success?: false, message: 'Gateway Rejected: fraud', errors: [],
                                              transaction:)
    end

    context 'with a valid nonce (sandbox)' do
      it 'charges the sandbox, marks the payment paid and sends the mails', :aggregate_failures do
        expect { checkout('fake-valid-nonce') }.to change { ActionMailer::Base.deliveries.count }.by(2)

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to eq('status' => 'ok', 'url' => transaction_complete_path(token:))
        expect(payment.reload).to be_paid
        expect(payment.transaction_id).to be_present
      end

      it 'charges the sandbox for a signed-in member', :aggregate_failures do
        # A distinct amount: the sandbox rejects a repeat of the same card and amount as a duplicate.
        event.update(cost: 26)
        sign_in(user)

        checkout('fake-valid-nonce')

        expect(response).to have_http_status(:ok)
        expect(payment.reload).to be_paid
      end
    end

    it 'passes the device data and the save flag to the sale' do
      allow(Payment).to receive(:find_by).and_return(payment)
      # The expectation returns nil, so the request ends in the generic error; only the arguments matter here.
      expect(payment).to receive(:sale!).with(
        'fake-valid-nonce', hash_including(device_data: 'device-data', save_payment_method: true)
      )

      checkout('fake-valid-nonce', device_data: 'device-data', save_payment_method: 'true')
    end

    it 'creates no vault customer for an anonymous payer (sandbox)', :aggregate_failures do
      event.update(cost: 33)

      checkout('fake-valid-nonce')

      expect(response).to have_http_status(:ok)
      expect(payment.reload.lookup_transaction.customer_details.id).to be_nil
    end

    it 'charges an Apple Pay nonce (sandbox)' do
      event.update(cost: 35)

      checkout('fake-apple-pay-visa-nonce')

      expect(response).to have_http_status(:ok)
    end

    context 'with a signed-in member (sandbox)' do
      before { sign_in(user) }

      it 'vaults the card onto the member when asked', :aggregate_failures do
        event.update(cost: 31)

        checkout('fake-valid-visa-nonce', save_payment_method: 'true')

        expect(response).to have_http_status(:ok)
        expect(vaulted_methods.size).to eq(1)
      end

      it 'ties the sale to the member without vaulting by default', :aggregate_failures do
        event.update(cost: 32)

        checkout('fake-valid-visa-nonce')

        expect(vaulted_methods).to be_empty
        expect(payment.reload.lookup_transaction.customer_details.id).to eq(user.reload.customer_id)
      end

      it 'accepts a nonce for an already vaulted card without duplicating it', :aggregate_failures do
        event.update(cost: 34)

        checkout(nonce_for_vaulted_card)

        expect(response).to have_http_status(:ok)
        expect(vaulted_methods.size).to eq(1)
      end
    end

    context 'with a declined sale (sandbox)' do
      # The sandbox declines amounts from 2000.00 to 2999.99; the fake "declined" nonces don't decline a sale.
      before { event.update(cost: 2001) }

      it 'returns the decline message and leaves the payment unpaid', :aggregate_failures do
        checkout('fake-valid-nonce')

        expect_failure(
          'Your payment was declined.', 'Please choose another payment method, or contact your card issuer.'
        )
        expect(payment.reload).not_to be_paid
      end
    end

    context 'when the gateway rejects the transaction' do
      before { stub_sale { gateway_rejection } }

      it 'returns the gateway-rejected message' do
        checkout('fake-valid-nonce')

        expect_failure('There was a problem processing your payment.', 'Please check the details and try again.')
      end
    end

    context 'when the sale raises' do
      before do
        allow(Bugsnag).to receive(:notify)
        stub_sale { raise StandardError, 'gateway down' }
      end

      it 'returns a generic error and leaves the payment unpaid', :aggregate_failures do
        checkout('fake-valid-nonce')

        expect_failure(
          'There was a problem processing the transaction.', 'You have not been billed.',
          status: :internal_server_error, kind: 'error'
        )
        expect(payment.reload).not_to be_paid
      end

      it 'reports the exception to Bugsnag' do
        expect(Bugsnag).to receive(:notify).with(instance_of(StandardError))

        checkout('fake-valid-nonce')
      end
    end

    context 'when something fails after the sale succeeded' do
      before do
        allow(Bugsnag).to receive(:notify)
        transaction = instance_double(Braintree::Transaction, id: 'paid-tx', status: 'submitted_for_settlement')
        stub_sale { instance_double(Braintree::SuccessfulResult, success?: true, transaction:) }
        allow(payment).to receive(:paid!).and_raise(StandardError, 'receipt generation failed')
      end

      it 'tells the customer the payment went through and not to pay again' do
        checkout('fake-valid-nonce')

        expect_failure(
          'Your payment went through, but something went wrong afterwards.',
          'Please do not pay again. Contact payments@bpsd9.org and we will sort it out.',
          status: :internal_server_error, kind: 'error'
        )
      end
    end

    it 'charges without sending a receipt when no email is given (sandbox)', :aggregate_failures do
      event.update(cost: 27)

      expect { checkout('fake-valid-nonce', email: nil) }.to change { ActionMailer::Base.deliveries.count }.by(1)

      expect(response).to have_http_status(:ok)
      expect(payment.reload).to be_paid
    end

    it 'rejects an already paid payment as JSON instead of charging it' do
      payment.paid!('already-paid')

      checkout('fake-valid-nonce')

      expect_failure('That has already been paid.', nil, status: :conflict)
    end

    it 'rejects an unknown token as JSON' do
      checkout('fake-valid-nonce', token: 'missing')

      expect_failure('Payment not found.', nil, status: :not_found)
    end
  end
end
