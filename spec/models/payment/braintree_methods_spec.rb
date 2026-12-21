# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Payment::BraintreeMethods do
  before { generic_seo_and_ao }

  let(:user) { create(:user) }
  let(:registration) { create(:registration, event: create(:event, cost: 20), email: 'payer@example.com') }
  let(:payment) { registration.payment }

  describe '#transaction_options' do
    def options(**)
      payment.transaction_options('nonce', **)
    end

    context 'with a member' do
      before { allow(Payment).to receive(:customer_id_for).with(user.id).and_return('cust_1') }

      it 'ties the sale to the member and vaults only when asked', :aggregate_failures do
        saved = options(user_id: user.id, email: 'payer@example.com', save_payment_method: true)
        unsaved = options(user_id: user.id, email: 'payer@example.com')

        expect(saved).to include(customer_id: 'cust_1', options: hash_including(store_in_vault_on_success: true))
        expect(saved).not_to have_key(:customer)
        expect(unsaved[:options]).to include(store_in_vault_on_success: false)
      end
    end

    context 'with an anonymous payer' do
      before { allow(Payment).to receive(:customer_id_for).with(nil).and_return(nil) }

      it 'passes the receipt email and never vaults', :aggregate_failures do
        opts = options(email: 'payer@example.com', save_payment_method: true)

        expect(opts).to include(customer: { email: 'payer@example.com' })
        expect(opts).not_to have_key(:customer_id)
        expect(opts[:options]).to include(store_in_vault_on_success: false)
      end

      it 'omits the customer without an email' do
        expect(options).not_to have_key(:customer)
      end

      it 'passes device data only when present', :aggregate_failures do
        expect(options(device_data: 'device-data')).to include(device_data: 'device-data')
        expect(options).not_to have_key(:device_data)
      end
    end

    it 'keeps the amount, nonce, custom fields and PayPal description', :aggregate_failures do
      allow(Payment).to receive(:customer_id_for).and_return(nil)
      opts = options(user_id: user.id)

      expect(opts).to include(amount: 20, payment_method_nonce: 'nonce')
      expect(opts[:custom_fields]).to eq(rails_payment_token: payment.token, rails_user_id: user.id)
      expect(opts[:options]).to include(submit_for_settlement: true, paypal: { description: payment.purchase_subject })
    end
  end

  describe '.customer_id_for (sandbox)' do
    it 'is nil without a member', :aggregate_failures do
      expect(Payment.customer_id_for(nil)).to be_nil
      expect(Payment.customer_id_for(0)).to be_nil
    end

    it 'creates a vault customer for a member and reuses it', :aggregate_failures do
      first = Payment.customer_id_for(user.id)

      expect(first).to be_present
      expect(user.reload.customer_id).to eq(first)
      expect(Payment.customer_id_for(user.id)).to eq(first)
    end

    it 'replaces a stored ID the vault no longer knows' do
      user.update(customer_id: 'no-such-customer')

      expect(Payment.customer_id_for(user.id)).not_to eq('no-such-customer')
    end

    it 'is nil when the vault refuses to create the customer' do
      failure = instance_double(Braintree::ErrorResult, success?: false, errors: [])
      customers = instance_double(Braintree::CustomerGateway, create: failure)
      allow(Payment).to receive(:gateway).and_return(instance_double(Braintree::Gateway, customer: customers))

      expect(Payment.customer_id_for(user.id)).to be_nil
    end
  end

  describe '#lookup_transaction (sandbox)' do
    it 'is false until the payment is paid' do
      expect(payment.lookup_transaction).to be(false)
    end

    it 'finds the paid transaction', :aggregate_failures do
      registration.event.update(cost: 37)
      result = payment.sale!('fake-valid-nonce')
      payment.paid!(result.transaction.id)

      expect(payment.lookup_transaction).to be_a(Braintree::Transaction)
      expect(payment.lookup_transaction.id).to eq(result.transaction.id)
    end
  end

  describe '.create_result_hash' do
    def failed_result
      error = instance_double(
        Braintree::ValidationError, code: '91564', message: 'Cannot use a payment_method_nonce more than once.'
      )

      instance_double(Braintree::ErrorResult, success?: false, message: 'Nonce reused', errors: [error])
    end

    it 'summarizes a success' do
      result = instance_double(Braintree::SuccessfulResult, success?: true)

      expect(Payment.create_result_hash(result)).to eq(status: :success, message: nil)
    end

    it 'summarizes a failure with its validation errors' do
      expect(Payment.create_result_hash(failed_result)).to eq(
        status: :failed, message: 'Nonce reused',
        errors: ['Error: 91564: Cannot use a payment_method_nonce more than once.']
      )
    end
  end
end
