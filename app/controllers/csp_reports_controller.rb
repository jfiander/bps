# frozen_string_literal: true

# Receives Content-Security-Policy violation reports from the checkout pages and forwards them to
# Bugsnag, one error per directive and blocked URI, minus browser-extension noise. Browsers post the
# reports themselves, with neither a session nor a CSRF token.
class CspReportsController < ApplicationController
  EXTENSION_SCHEMES = %w[chrome-extension moz-extension safari-web-extension safari-extension].freeze
  # jQuery 1.x feature-detects event bubbling by setting an "onsubmit" attribute on a detached element,
  # which browsers report as an inline handler on every page load. Development serves the bundle as
  # application.debug-<digest>.js.
  OWN_BUNDLE = %r{/assets/application(?:\.debug)?-[0-9a-f]+\.js\z}

  skip_forgery_protection
  skip_before_action :load_layout_images, :meta_tags
  rate_limit to: 60, within: 1.minute, only: :create

  def create
    report = parsed_report
    notify(report) if report.present? && !extension_noise?(report) && !jquery_feature_test?(report)

    head :no_content
  end

private

  def parsed_report
    report = JSON.parse(request.raw_post)['csp-report']
    report.is_a?(Hash) ? report : {}
  rescue JSON::ParserError, TypeError
    {}
  end

  def extension_noise?(report)
    [report['blocked-uri'], report['source-file']].compact.any? do |uri|
      EXTENSION_SCHEMES.any? { |scheme| uri.start_with?("#{scheme}:") }
    end
  end

  def jquery_feature_test?(report)
    report['violated-directive'] == 'script-src-attr' && report['blocked-uri'] == 'inline' &&
      report['source-file'].to_s.match?(OWN_BUNDLE)
  end

  # One Bugsnag error per directive and blocked host, and at most one event per hour for each: a
  # missing host otherwise produces a report per resource, per icon, per page view.
  def notify(report)
    violation = BPS::CspViolation.new("#{report['violated-directive']}: #{report['blocked-uri']}")
    where = report.slice('disposition', 'source-file', 'line-number', 'script-sample').compact
    Rails.logger.info("CSP violation on #{report['document-uri']}: #{violation.message} #{where.to_json}")

    signature = "csp:#{report['violated-directive']}:#{blocked_host(report['blocked-uri'])}"
    return unless Rails.cache.write(signature, true, expires_in: 1.hour, unless_exist: true)

    Bugsnag.notify(violation) do |event|
      event.grouping_hash = signature
      event.add_metadata(:csp_report, report)
    end
  end

  # "inline", "eval" and the like come through as-is; URLs are reduced to their host.
  def blocked_host(blocked_uri)
    URI.parse(blocked_uri.to_s).host || blocked_uri.to_s
  rescue URI::InvalidURIError
    blocked_uri.to_s
  end
end
