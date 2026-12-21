# frozen_string_literal: true

namespace :mail do
  desc 'Re-send receipt email, to the payer by default or to the given address'
  task :resend_receipt, %i[payment_id email] => :environment do |_task, args|
    payment = Payment.find(args.payment_id.to_i)
    raise '*** Paid in-person' if payment.transaction_id == 'in-person'

    customer = payment.customer
    email = args.email.presence || (customer.respond_to?(:email) ? customer.email : customer)
    ReceiptMailer.receipt(payment, payment.lookup_transaction, email:).deliver
  end
end
