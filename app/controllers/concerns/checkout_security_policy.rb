# frozen_string_literal: true

# Content Security Policy for the pages that render the checkout. Scripts are allowed by host plus the
# per-request nonce our inline code carries; no unsafe-inline, unsafe-eval or strict-dynamic. The
# other directives allow what Braintree, PayPal and the Font Awesome kit load. Sandbox and production
# hosts are both listed, so staging exercises the exact policy production sends.
#
# Report-only while Drop-in and the new checkout coexist; enforced once Drop-in is deleted.
module CheckoutSecurityPolicy
  extend ActiveSupport::Concern

  REPORT_PATH = '/csp-violation-report'

  # The Font Awesome kit loader is on kit.fontawesome.com; a Pro kit then fetches its icon packs, CSS
  # and fonts from ka-p.fontawesome.com (a free kit would use ka-f). The kit's domain allowlist admits
  # localhost but not 127.0.0.1, which is why the system specs serve on localhost.
  FONTAWESOME_HOSTS = %w[https://ka-p.fontawesome.com https://ka-f.fontawesome.com].freeze
  SCRIPT_HOSTS = [
    'https://js.braintreegateway.com', 'https://www.paypal.com', 'https://www.paypalobjects.com',
    'https://c.paypal.com', 'https://kit.fontawesome.com', *FONTAWESOME_HOSTS
  ].freeze
  STYLE_HOSTS = FONTAWESOME_HOSTS
  FONT_HOSTS = FONTAWESOME_HOSTS
  FRAME_HOSTS = %w[
    https://assets.braintreegateway.com https://www.paypal.com https://www.sandbox.paypal.com
    https://checkout.paypal.com https://checkout.sandbox.paypal.com https://c.paypal.com
    https://c.sandbox.paypal.com
  ].freeze
  CONNECT_HOSTS = %w[
    https://api.braintreegateway.com https://api.sandbox.braintreegateway.com
    https://client-analytics.braintreegateway.com https://client-analytics.sandbox.braintreegateway.com
    https://*.braintree-api.com https://www.paypal.com https://www.sandbox.paypal.com
    https://c.paypal.com https://c.sandbox.paypal.com https://b.stats.paypal.com
    https://ka-p.fontawesome.com https://ka-f.fontawesome.com
  ].freeze

  class_methods do
    # Declares the policy for the given actions. Pages served through the legacy Drop-in switch carry
    # no policy, so their expected violations don't flood the reports.
    def checkout_security_policy(only:)
      before_action(only:) { @checkout_page = true }
      content_security_policy(only:, unless: :legacy_dropin_checkout?) do |policy|
        CheckoutSecurityPolicy.configure(policy)
      end
      content_security_policy_report_only(only:)
    end
  end

  def self.configure(policy)
    own = [:self, asset_host].compact

    policy.default_src(:self)
    # strict-dynamic: trust flows from our nonced script tags to what they inject (the Font Awesome
    # kit's inline bootstrap, the PayPal SDK, FraudNet), so no unsafe-inline is needed. Browsers that
    # honor it ignore the host list, which stays for older ones. report-sample puts the first
    # characters of a blocked inline script into its report.
    policy.script_src(*own, *SCRIPT_HOSTS, :strict_dynamic, :report_sample)
    policy.style_src(*own, :unsafe_inline, *STYLE_HOSTS)
    policy.font_src(*own, :data, *FONT_HOSTS)
    policy.img_src(:self, :data, :https)
    policy.frame_src(*FRAME_HOSTS)
    policy.connect_src(:self, *CONNECT_HOSTS)
    policy.form_action(:self)
    policy.base_uri(:self)
    policy.object_src(:none)
    policy.frame_ancestors(:self)
    policy.report_uri(REPORT_PATH)
  end

  # Production and staging serve the bundle from a separate asset host; development and test don't.
  def self.asset_host
    host = Rails.configuration.action_controller.asset_host
    "https://#{host}" if host.present?
  end
end
