# Everything that talks to Kit lives in this module (app/lib/kit/). Nothing else in app/ may name
# api.kit.com or Faraday: spec/architecture/boundaries_spec.rb enforces it (CON-001 I-09).
module Kit
  # Base class, so a caller can rescue "anything Kit did" in one line.
  class Error < StandardError
    attr_reader :status

    def initialize(message = nil, status: nil)
      super(message)
      @status = status
    end
  end

  # 401: the token is wrong, revoked or expired.
  class Unauthorized < Error; end

  # 422: Kit rejected what we sent. The message is Kit's own, joined with "; ".
  class Unprocessable < Error; end

  # 429: slow down. retry_after is in seconds.
  class RateLimited < Error
    attr_reader :retry_after

    def initialize(message = nil, status: 429, retry_after: Client::DEFAULT_RETRY_AFTER)
      super(message, status: status)
      @retry_after = retry_after
    end
  end

  # No Kit connection exists yet, so there is no token to call Kit with. Kit::TokenManager raises it until the owner
  # has connected through /auth/kit.
  class NotConnected < Error; end

  # The stored connection is marked lost (Kit refused the refresh token with invalid_grant). Nothing is sent to Kit
  # until the owner connects again through /auth/kit (CON-001 I-07).
  class ConnectionLost < Error; end

  # 400 with error "invalid_grant" on the token URL: the code or the refresh token is no longer valid. The message
  # is Kit's own error_description and nothing else.
  class InvalidGrant < Error; end

  # 5xx, timeouts, connection failures: Kit (or the network) is not answering properly. kind says which, when no
  # HTTP status came back: :timeout (a connect or read timeout) or :no_answer (refused, reset, unknown host). It is
  # decided from the exception class, never from message text.
  class Unavailable < Error
    attr_reader :kind

    def initialize(message = nil, status: nil, kind: nil)
      super(message, status: status)
      @kind = kind
    end
  end

  # A 2xx answer whose body does not match the schema we recorded. paths lists the failing JSON pointers.
  class ShapeDrift < Error
    attr_reader :shape, :paths

    def initialize(shape:, paths:, detail: nil, status: nil)
      @shape = shape
      @paths = paths
      super([ "response does not match #{shape} at #{paths.join(', ')}", detail ].compact.join(": "), status: status)
    end
  end
end
