# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  # Kit subscriber data (Slice 1): never in the log, even if a body is parsed by mistake.
  :first_name, :fields,
  # Kit's OAuth callback carries a one-time code and the state nonce in the query string (Slice 2). Anchored, so a
  # bare :state would not also hide the Incident column of that name from the logged attributes.
  /\Acode\z/, /\Astate\z/
]
# The authorize redirect carries the state in its URL, so the "Redirected to" log line must not print it.
Rails.application.config.filter_redirect << %r{/oauth/authorize}
