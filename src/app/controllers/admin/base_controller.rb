module Admin
  # Everything under /admin (CON-days-since-003 section 3, sprint review resolution 16). HTTP basic auth: user
  # "admin" and the password in ADMIN_PASSWORD, both compared in constant time, and at most ten requests a minute
  # per address (429 after that). The password is asked before the CSRF token, so a stranger always gets 401. CSRF
  # protection stays on for whoever has the password. In production a blank or unset ADMIN_PASSWORD refuses every
  # request; in development and test the default is "dev" (SPEC section 5.3). An empty password is refused
  # everywhere.
  class BaseController < ApplicationController
    USERNAME = "admin".freeze
    DEV_PASSWORD = "dev".freeze

    # Ten requests a minute per address, counted before the password is checked, so a flood of guesses is slowed
    # down. Rails 8 counts in the controller cache store (solid_cache in production).
    rate_limit to: 10, within: 1.minute

    # Rails adds the CSRF check first. It is taken off here and put back after the password check, so that no
    # password gets 401 and not 422 (AC-052, I-07).
    skip_forgery_protection
    before_action :no_store
    before_action :authenticate
    protect_from_forgery with: :exception

    private

    def no_store
      response.headers["Cache-Control"] = "no-store"
    end

    def authenticate
      expected = expected_password
      allowed = authenticate_with_http_basic do |user, password|
        # & and not &&: both compares always run.
        expected.present? & password.present? & secure_equal?(user, USERNAME) & secure_equal?(password, expected.to_s)
      end
      request_http_basic_authentication("Days Since admin") unless allowed
    end

    def expected_password
      configured = ENV["ADMIN_PASSWORD"].to_s
      return configured unless configured.strip.empty?

      Rails.env.production? ? nil : DEV_PASSWORD
    end

    def secure_equal?(given, expected)
      ActiveSupport::SecurityUtils.secure_compare(given.to_s, expected)
    end
  end
end
