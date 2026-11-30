# Evidence.mask: the one place that hides emails and secrets before anything is stored or shown (AS section 4,
# SPEC section 5.4, CON-003 section 2.2). It has no dependencies on the rest of the app, so models and services
# can both call it. It never changes its input and is idempotent: masking twice gives the same result.
module Evidence
  # Letters and digits in any script, so "jöhn@exämple.com" counts. "%40" is an email "@" written for a URL.
  EMAIL = /[\p{L}\p{N}._+\-]+(?:@|%40)[\p{L}\p{N}\-]+(?:\.[\p{L}\p{N}\-]+)+/
  REDACTED = "<redacted>".freeze
  MASKED_EMAIL = "x@example.com".freeze

  # The words that make a name secret-like: "access_token", "clientSecret", "X-Some-Api-Key".
  WORD = "(?:secret|token|password|authorization|api[_-]?key)".freeze

  # A hash key counts as secret-like once normalised (camelCase and dashes become snake_case) when it is, or ends
  # in, one of the words, with an optional "_value". "access_token" matches; "token_health" does not.
  SECRET_KEY = /\A(?:.*_)?(?:secret|token|password|authorization|api_key)(?:_value)?\z/

  # Text forms. Each keeps the label and replaces only the value.
  TEXT_RULES = [
    [ /(\b(?:Bearer|Basic)\s+)[^\s"',;]+/i, '\1<redacted>' ],
    [ /(\bauthorization\s*:\s*(?:(?:Bearer|Basic|Token|Digest)\s+)?)[^\s"',;]+/i, '\1<redacted>' ],
    # name=value in a query string or form body: access_token=..., client_secret=..., password=..., api_key=...
    [ /(\b[\w-]*#{WORD}\s*=\s*)[^\s&"',;]+/i, '\1<redacted>' ],
    # Any "X-<vendor>-Api-Key: value" header, which includes Kit's. Written without the vendor name on purpose:
    # boundaries_spec allows that name only inside app/lib/kit/.
    [ /(\bX-[\w-]*Api-Key\s*:\s*)[^\s"',;]+/i, '\1<redacted>' ],
    [ /(\bX-[\w-]*Signature\s*:\s*)[^\s"']+/i, '\1<redacted>' ],
    # JSON text, also JSON inside a JSON string, where the quotes arrive as \" . A string value, then a bare one.
    [ /(\\?"[\w-]*#{WORD}\\?"\s*:\s*)(\\?")(?:[^"\\]|\\(?!"))*(\\?")/i, '\1\2<redacted>\3' ],
    [ /(\\?"[\w-]*#{WORD}\\?"\s*:\s*)(?!\\?")[^\s,}\]]+/i, '\1"<redacted>"' ],
    # Plain words: "the token tok_abc123 was rejected". The value must contain a digit, so "token health" stays.
    [ /(\b(?:token|secret|password)\s+)(?=[\w.\-]*\d)[\w.\-]+/i, '\1<redacted>' ]
  ].freeze

  def self.mask(value)
    case value
    when Hash then mask_hash(value)
    when Array then value.map { |item| mask(item) }
    when String then mask_string(value)
    when Symbol then mask_string(value.to_s).to_sym
    else value
    end
  end

  def self.mask_hash(hash)
    hash.each_with_object({}) do |(key, item), masked|
      safe_key = (key.is_a?(String) || key.is_a?(Symbol)) ? mask(key) : key
      masked[safe_key] = secret_key?(key) ? REDACTED : mask(item)
    end
  end
  private_class_method :mask_hash

  def self.secret_key?(key)
    return false unless key.is_a?(String) || key.is_a?(Symbol)

    key.to_s.gsub(/([a-z\d])([A-Z])/, '\1_\2').tr("-", "_").downcase.match?(SECRET_KEY)
  end
  private_class_method :secret_key?

  def self.mask_string(text)
    TEXT_RULES.reduce(text) { |current, (pattern, replacement)| current.gsub(pattern, replacement) }.gsub(EMAIL, MASKED_EMAIL)
  end
  private_class_method :mask_string
end
