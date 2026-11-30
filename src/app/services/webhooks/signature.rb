require "openssl"

module Webhooks
  # Checks the X-Kit-Signature header of a delivery (CON-days-since-002 sections 1 and 2.1).
  # Kit signs "<t>.<raw body>" with HMAC-SHA256 and sends "t=<unix>,v1=<hex>".
  # verify never raises on bad input. It answers :ok, :stale or :bad_signature.
  module Signature
    WINDOW_SECONDS = 300
    MAX_BODY_BYTES = 1024 * 1024
    # Same rule as WEBHOOK_SIGNATURE_HEADER, but with \A and \z: in Ruby ^ and $ match at line breaks,
    # so a header with a trailing newline would slip through.
    HEADER = /\At=([0-9]{9,11}),v1=([0-9a-f]{64})\z/

    def self.verify(header:, raw_body:, now: Time.now.to_i)
      match = HEADER.match(header.to_s)
      return :bad_signature unless match

      return :stale if (now - match[1].to_i).abs > WINDOW_SECONDS

      # The digits exactly as the sender wrote them (not to_i, which would drop a leading zero).
      message = "#{match[1]}.#{raw_body}"
      # Check every secret (no early exit), each with a constant-time compare.
      results = secrets.map do |secret|
        expected = OpenSSL::HMAC.hexdigest("SHA256", secret, message)
        ActiveSupport::SecurityUtils.secure_compare(expected, match[2])
      end
      results.any? ? :ok : :bad_signature
    end

    # Builds the header Kit would send: "t=<unix>,v1=<hex HMAC-SHA256(secret, "<t>.<raw body>")>". Used by the
    # signature_replay check to post probes to our own endpoint. A blank secret would sign with an empty key
    # that anyone can reproduce, so it raises.
    def self.sign(raw_body, t:, secret:)
      raise ArgumentError, "secret must not be blank" if secret.to_s.strip.empty?

      "t=#{t},v1=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "#{t}.#{raw_body}")}"
    end

    # Read at call time, not at boot, so specs can set them. A blank secret is dropped: an empty HMAC key
    # would let anyone forge a delivery.
    def self.secrets
      [ ENV["KIT_WEBHOOK_SECRET"], ENV["KIT_WEBHOOK_SECRET_PREVIOUS"] ].map { |s| s.to_s.strip.empty? ? nil : s }.compact
    end
    private_class_method :secrets
  end
end
