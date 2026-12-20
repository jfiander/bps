# frozen_string_literal: true

# A per-request nonce for the inline scripts on the checkout pages. There is deliberately no global
# policy here: CheckoutSecurityPolicy declares the policy per controller, so only the pages that
# render the checkout send a Content-Security-Policy header, and the nonce is only emitted with it.
Rails.application.configure do
  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src]
end
