# frozen_string_literal: true

module BraintreeHelper
  # This module defines no public methods.
  def _; end

private

  # Either enabled for everyone, or a comma-separated list of user IDs it is enabled for.
  def braintree_enabled?
    ENV['ENABLE_BRAINTREE'] == 'enabled' ||
      current_user&.id.in?(ENV['ENABLE_BRAINTREE'].to_s.split(',').map(&:to_i))
  end

  def transaction_details
    @token = clean_params[:token]
    return unless @payment ||= Payment.find_by(token: @token)
    return not_payable unless payable_payment?

    @receipt = current_user&.email
    @transaction_amount = @payment.transaction_amount
    @purchase_info = @payment.purchase_info
    @purchase_subject = @payment.purchase_subject
  end

  def clean_params
    params.permit(:payment_method_nonce, :token, :email, :code, :device_data, :save_payment_method)
  end

  def load_payment
    @token = clean_params[:token]
    @payment = Payment.find_by(token: @token)

    return payment_not_found if @payment.nil?
    return payment_no_cost unless @payment.cost?

    payment_not_payable unless @payment.payable?
  end

  def payment_not_found = reject_request('Payment not found.', :alert, status: :not_found)

  def payment_no_cost = reject_request('That has no cost.', :notice)

  def payment_not_payable = reject_request('That is not eligible to be paid.', :notice)

  def already_paid?
    @payment&.paid
  end

  def user?
    @payment&.registration? && @payable&.user?
  end

  def redirect_to_root
    reject_request("We're sorry, but payments are not currently enabled.", :notice, status: :service_unavailable)
  end

  def block_duplicate_payments = reject_request('That has already been paid.', :notice, status: :conflict)

  def not_payable = reject_request("Sorry – that isn't payable.", :alert)

  def require_user
    return if @payable&.user == current_user

    reject_request("Sorry – that wasn't your registration.", :alert, status: :forbidden)
  end

  # A page visit gets a flash and a redirect; the checkout's JSON request gets a JSON error instead.
  def reject_request(message, kind, status: :unprocessable_content)
    if request.format.json?
      render json: { status: 'failed', alert: message, error: nil }, status:
    else
      flash[kind] = message
      redirect_to root_path
    end
  end

  def valid_payable_models
    %w[registration member_application user generic_payment]
  end

  def payable_payment?
    @payment.parent_type.in?(valid_payable_models.map(&:camelize))
  end

  # Keyed by transaction status, plus the one gateway message that arrives without a transaction.
  def result_flash_for(key)
    {
      'failed' => failed_hash, 'gateway_rejected' => rejected_hash, 'voided' => voided_hash,
      'processor_declined' => declined_hash, 'unrecognized' => unrecognized_hash,
      'authorization_expired' => expired_hash, 'settlement_declined' => unsettled_hash,
      'Cannot use a payment_method_nonce more than once.' => nonce_hash
    }[key.to_s]
  end

  def generic_flash
    { alert: 'There was a problem processing the transaction.', error: 'You have not been billed.' }
  end

  def paid_but_failed_flash
    {
      alert: 'Your payment went through, but something went wrong afterwards.',
      error: 'Please do not pay again. Contact payments@bpsd9.org and we will sort it out.'
    }
  end

  def failed_hash
    { alert: 'Your payment has failed.', error: 'Please try again.' }
  end

  def rejected_hash
    {
      alert: 'There was a problem processing your payment.',
      error: 'Please check the details and try again.'
    }
  end

  def declined_hash
    {
      alert: 'Your payment was declined.',
      error: 'Please choose another payment method, or contact your card issuer.'
    }
  end

  def unrecognized_hash
    { alert: 'There was an unrecognized error.', error: 'Please try again.' }
  end

  def expired_hash
    { alert: 'Your payment authorization has expired.', error: 'Please try again.' }
  end

  def unsettled_hash
    {
      alert: 'Your payment was declined at settlement.',
      error: 'Please choose another payment method.'
    }
  end

  def voided_hash
    { alert: 'This transaction has been voided.', error: 'Please try again.' }
  end

  def nonce_hash
    { alert: 'This page has expired.', error: 'Please refresh the page and try again.' }
  end
end
