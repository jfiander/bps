# frozen_string_literal: true

# Braintree API implementation
class Payment
  module BraintreeMethods
    extend ActiveSupport::Concern

    module ClassMethods
      TRANSACTION_SUCCESS_STATUSES = [
        Braintree::Transaction::Status::Authorizing,
        Braintree::Transaction::Status::Authorized,
        Braintree::Transaction::Status::Settled,
        Braintree::Transaction::Status::SettlementConfirmed,
        Braintree::Transaction::Status::SettlementPending,
        Braintree::Transaction::Status::Settling,
        Braintree::Transaction::Status::SubmittedForSettlement
      ].freeze

      def gateway
        Braintree::Gateway.new(
          environment: environment,
          merchant_id: ENV['BRAINTREE_MERCHANT_ID'],
          public_key: ENV['BRAINTREE_PUBLIC_KEY'],
          private_key: ENV['BRAINTREE_PRIVATE_KEY']
        )
      end

      def client_token(user_id: nil)
        customer = customer(user_id)
        opts = { customer_id: customer&.id }
        opts[:options] = { verify_card: true } if opts[:customer_id].present?
        gateway.client_token.generate(opts)
      end

      def create_result_hash(result)
        return success_hash if result.success?

        failed_hash(result)
      end

      # The member's vault customer ID, creating the customer on first use; nil for anonymous payers.
      def customer_id_for(user_id) = customer(user_id)&.id

    private

      def environment
        allow_live_transactions? ? :production : :sandbox
      end

      def allow_live_transactions?
        Rails.env.production? &&
          ENV['ENABLE_BRAINTREE'].present? &&
          ENV['ENABLE_BRAINTREE'] != 'disabled'
      end

      def customer(user_id = nil)
        return if user_id.nil?
        return unless (user = User.find_by(id: user_id))

        customer = find_customer(user)
        return customer if customer.present?

        create_customer(user)
      end

      def find_customer(user)
        gateway.customer.find(user.customer_id) if user.customer_id.present?
      rescue Braintree::NotFoundError
        nil
      end

      def create_customer(user)
        result = gateway.customer.create(first_name: user.first_name, last_name: user.last_name, email: user.email)

        unless result.success?
          Rails.logger.debug(result.errors)
          return
        end

        user.update(customer_id: result.customer.id)
        result.customer
      end

      def success_hash
        { status: :success, message: nil }
      end

      def failed_hash(result)
        {
          status: :failed,
          message: result&.message,
          errors: result&.errors&.map { |e| "Error: #{e.code}: #{e.message}" }
        }
      end
    end

    def sale!(nonce, **)
      self.class.gateway.transaction.sale(transaction_options(nonce, **))
    end

    # A signed-in member's sale is tied to their vault customer, and the payment method is stored
    # there only when they asked for it. An anonymous payer's sale carries only the receipt email,
    # which creates no customer. device_data is the fraud-screening blob from the client.
    def transaction_options(nonce, email: nil, user_id: nil, device_data: nil, save_payment_method: false)
      customer_id = self.class.customer_id_for(user_id)
      save = save_payment_method.present? && customer_id.present?
      options = {
        amount:, payment_method_nonce: nonce, custom_fields: custom_fields(user_id), options: braintree_options(save:)
      }
      options[:customer_id] = customer_id if customer_id.present?
      options[:customer] = { email: } if customer_id.blank? && email.present?
      options[:device_data] = device_data if device_data.present?

      options
    end

    def lookup_transaction
      return false unless paid?

      self.class.gateway.transaction.find(transaction_id)
    end

  private

    def custom_fields(user_id = nil)
      { rails_payment_token: token, rails_user_id: user_id }
    end

    def braintree_options(save:)
      { submit_for_settlement: true, store_in_vault_on_success: save, paypal: { description: purchase_subject } }
    end
  end
end
