# frozen_string_literal: true

class BraintreeController < ApplicationController
  include BraintreeHelper
  include CheckoutSecurityPolicy

  checkout_security_policy(only: %i[index set_promo ask_to_pay done])

  before_action :redirect_to_root, except: %i[refunds terms], unless: :braintree_enabled?

  before_action :load_payment, only: %i[index set_promo ask_to_pay checkout]
  before_action :prepare_receipt_email, only: %i[checkout]

  before_action :transaction_details, only: %i[index set_promo ask_to_pay done]
  before_action :generate_client_token, only: %i[index set_promo ask_to_pay]

  def index; end

  def ask_to_pay; end

  def checkout
    @result = submit_transaction
    process_result

    if @result.success?
      process_success
      render json: { status: 'ok', url: transaction_complete_path(token: @token) }
    else
      render json: { status: 'failed', **@result_flash }, status: :unprocessable_content
    end
  rescue StandardError => e
    report_checkout_error(e)
  end

  def set_promo
    if promo_params[:code].present?
      @purchase_info[:promo_code] = promo_params[:code]
      @payment.attach_promo_code(@purchase_info[:promo_code])
      @transaction_amount = @payment.transaction_amount
      @payment.parent.update(override_comment: "Promo Code: #{@purchase_info[:promo_code]}")
    end

    render :index
  end

  def done; end

  def refunds; end

  def terms; end

private

  # A missing or stale CSRF token on the checkout's JSON request gets the "page expired" message;
  # page visits keep the application-wide redirect.
  def handle_unverified_request
    return super unless request.format.json?

    render json: { status: 'failed', **nonce_hash }, status: :unprocessable_content
  end

  def generate_client_token
    @client_token = Payment.client_token(user_id: current_user&.id)
  end

  def promo_params
    params.permit(:code)
  end

  def prepare_receipt_email
    @receipt = clean_params[:email].presence
  end

  # user_id always comes from the session, never from the request, so the save flag can only ever
  # attach a payment method to the signed-in member's own vault customer.
  def submit_transaction
    @payment.sale!(clean_params[:payment_method_nonce], **sale_options)
  end

  def sale_options
    {
      email: @receipt, user_id: current_user&.id, device_data: clean_params[:device_data],
      save_payment_method: save_payment_method?
    }
  end

  # cast gives nil for a missing or empty parameter; the comparison makes that a plain false.
  def save_payment_method? = ActiveModel::Type::Boolean.new.cast(clean_params[:save_payment_method]) == true

  def process_result
    @result_response = Payment.create_result_hash(@result)
    @result_flash = flash_for_result
  end

  # The transaction status is the reliable key; the message is processor text, except for the
  # consumed-nonce case, which has no transaction.
  def flash_for_result
    result_flash_for(@result.transaction&.status) || result_flash_for(@result_response[:message]) || generic_flash
  end

  def slack_notification(payment)
    SlackNotification.new(
      channel: :notifications, type: :info, title: 'Payment Received',
      fallback: 'A payment was successfully completed.',
      fields: {
        'Amount' => payment.transaction_amount,
        'Receipt' => "<#{receipt_url(payment.token)}|Receipt>"
      }.merge(promo_field(payment))
    ).notify!
  end

  def promo_field(payment)
    promo = payment&.promo_code&.code
    promo.present? ? { 'Promo code' => promo } : {}
  end

  def process_success
    transaction = @result.transaction
    @payment.paid!(transaction.id)
    ReceiptMailer.paid(@payment).deliver
    send_parent_email(@payment.parent)
    send_receipt_email(transaction)
    slack_notification(@payment)
  end

  def send_parent_email(parent)
    case parent
    when Registration
      RegistrationMailer.confirm(parent).deliver if parent.event.advance_payment
    when MemberApplication
      MemberApplicationMailer.new_application(parent).deliver
      new_application_slack_notification(parent)
    end
  end

  def new_application_slack_notification(application)
    SlackNotification.new(
      channel: :notifications, type: :info, title: 'Membership Application Received',
      fallback: 'Someone has applied for membership.',
      fields: new_application_slack_fields(
        "#{application.primary.first_name} #{application.primary.last_name}",
        application.primary.email,
        application.member_applicants.count
      )
    ).notify!
  end

  def new_application_slack_fields(name, email, number)
    [
      { 'title' => 'Primary applicant name', 'value' => name, 'short' => true },
      { 'title' => 'Primary applicant email', 'value' => email, 'short' => true },
      { 'title' => 'Number of applicants', 'value' => number, 'short' => true }
    ]
  end

  def send_receipt_email(transaction)
    return if @receipt.blank?

    ReceiptMailer.receipt(@payment, transaction, email: @receipt).deliver
  end

  # The browser only ever sees our own copy (D17); the exception and the gateway result go to Bugsnag.
  # A failure after a successful sale must not read as "not billed", or the customer pays twice.
  def report_checkout_error(error)
    Bugsnag.notify(error) { |report| report.add_metadata(:checkout, token: @token, result: @result_response) }
    message = @result&.success? ? paid_but_failed_flash : generic_flash

    render json: { status: 'error', **message }, status: :internal_server_error
  end
end
