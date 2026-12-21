# frozen_string_literal: true

require 'rails_helper'

# Drives the real checkout in headless Chrome against the Braintree sandbox: the braintree-web
# components load from Braintree's CDN and the card fields are Braintree's iframes. Every sale uses
# its own amount, because the sandbox rejects a repeat of the same card and amount as a duplicate.
RSpec.describe 'Checkout', :braintree_sandbox do
  before { generic_seo_and_ao }

  let(:user) { create(:user) }

  def registration_for(cost, user: nil)
    create(:registration, event: create(:event, cost:), user:, email: user ? nil : 'payer@example.com')
  end

  def fill_hosted_field(name, value)
    within_frame(find("iframe[name='braintree-hosted-field-#{name}']")) { find('input').set(value) }
  end

  def fill_card(number: '4111111111111111', name: 'Pat Payer')
    expect(page).to have_css("iframe[name='braintree-hosted-field-number']", wait: 15)
    fill_hosted_field('cardholderName', name) if name
    fill_hosted_field('number', number)
    fill_hosted_field('expirationDate', 1.year.from_now.strftime('%m%y'))
    fill_hosted_field('cvv', '123')
    fill_hosted_field('postalCode', '12345')
  end

  def visit_checkout(registration)
    visit(pay_path(token: registration.payment.token))
    expect(page).to have_css('#pay-button', wait: 15)
  end

  it 'pays with a card and lands on the confirmation page' do
    registration = registration_for(41)
    visit_checkout(registration)
    fill_card
    fill_in('email', with: 'payer@example.com')

    click_button('Pay $41.00')

    expect(page).to have_content('Payment Complete!', wait: 20)
    expect(registration.payment.reload).to be_paid
  end

  it 'shows the decline message and leaves the payment unpaid' do
    registration = registration_for(2002)
    visit_checkout(registration)
    fill_card

    click_button('Pay $2,002.00')

    expect(page).to have_content('Your payment was declined.', wait: 20)
    expect(registration.payment.reload).not_to be_paid
  end

  # The sandbox's Premium fraud tools reject this test card; production is on the Basic tier.
  it 'shows the gateway-rejected message for a card the gateway refuses' do
    registration = registration_for(42)
    visit_checkout(registration)
    fill_card(number: '4000111111111511')

    click_button('Pay $42.00')

    expect(page).to have_content('There was a problem processing your payment.', wait: 20)
  end

  it 'asks for the missing card details instead of charging' do
    registration = registration_for(43)
    visit_checkout(registration)
    fill_card(name: nil)

    click_button('Pay $43.00')

    expect(page).to have_content('Please check the highlighted card details.', wait: 10)
    expect(registration.payment.reload).not_to be_paid
  end

  it 'lets a member save a card and pay with it next time' do
    sign_in(user)
    visit_checkout(registration_for(44, user:))
    fill_card
    check('save-payment-method')
    click_button('Pay $44.00')
    expect(page).to have_content('Payment Complete!', wait: 20)

    visit_checkout(registration_for(45, user:))
    expect(page).to have_content('ending in 1111', wait: 15)
    click_button('Pay $45.00')
    expect(page).to have_content('Payment Complete!', wait: 20)
  end
end
