# frozen_string_literal: true

module BPS
  # A Content-Security-Policy violation reported by a browser, raised nowhere and only ever handed to
  # Bugsnag so each distinct violation shows up as one error there.
  class CspViolation < StandardError; end
end
