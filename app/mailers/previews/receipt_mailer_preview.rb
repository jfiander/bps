# frozen_string_literal: true

class ReceiptMailerPreview < ApplicationMailerPreview
  EMAIL = 'test-customer@example.com'

  def receipt
    ReceiptMailer.receipt(payment, transaction, email: EMAIL)
  end

  def receipt_manual
    ReceiptMailer.receipt(payment, card_transaction, email: EMAIL)
  end

  def receipt_paypal
    ReceiptMailer.receipt(payment, paypal_transaction, email: EMAIL)
  end

  def receipt_apple_pay
    ReceiptMailer.receipt(payment, apple_pay_transaction, email: EMAIL)
  end

  def receipt_with_promo_code
    ReceiptMailer.receipt(payment_with_promo_code, transaction, email: EMAIL)
  end

private

  def payment = Payment.new

  def payment_with_promo_code
    Payment.new(promo_code: PromoCode.new(code: 'testing123', valid_at: 1.hour.ago))
  end

  # A real sandbox sale. The fake PayPal nonces only work on a mocked PayPal sandbox, and ours is
  # linked to a PayPal sandbox account, so the PayPal and Apple Pay previews are built from hashes.
  # The cents vary so two previews in a row aren't rejected as duplicates.
  def transaction
    gateway.transaction.sale(
      amount: "10.#{rand(10..99)}", payment_method_nonce: 'fake-valid-nonce',
      options: { submit_for_settlement: true }
    ).transaction
  end

  # Dedicated, separate gateway instance that is always sandboxed for preview.
  def gateway
    Braintree::Gateway.new(
      environment: :sandbox,
      merchant_id: ENV['BRAINTREE_MERCHANT_ID'],
      public_key: ENV['BRAINTREE_PUBLIC_KEY'],
      private_key: ENV['BRAINTREE_PRIVATE_KEY']
    )
  end

  def card_transaction
    manual_transaction(credit_card: { card_type: 'Visa', image: nil, last_4: '1234' })
  end

  def paypal_transaction
    manual_transaction(paypal: { email: 'payer@example.com', image: nil })
  end

  def apple_pay_transaction
    manual_transaction(apple_pay: { card_type: 'Apple Pay - Visa', image: nil, last_4: '1234' })
  end

  # The shape ReceiptMailer#transaction_details builds from a Braintree::Transaction.
  def manual_transaction(payment_details)
    {
      id: 'test-id', amount: '11.00', date: '2018-03-07', promo_code: nil,
      payment: { credit_card: nil, paypal: nil, apple_pay: nil }.merge(payment_details)
    }
  end
end
