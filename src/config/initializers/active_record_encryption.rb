# Active Record encryption keys (SPEC section 5.3, sprint CAP-002 resolution 11). KitConnection stores the Kit
# access and refresh token encrypted with these. The rules, one per environment:
#   test         fixed throwaway keys below. The test database only ever holds fake tokens.
#   development  the three ACTIVE_RECORD_ENCRYPTION_* variables when all are set, otherwise three keys derived from
#                this checkout's own secret_key_base (Rails keeps it in the git-ignored tmp/local_secret.txt).
#                No key is ever written in a file that is committed: this repository is public.
#   production   the three variables only. A blank one stops the boot and names the variable. There is no default.
module ActiveRecordEncryptionKeys
  VARIABLES = {
    primary_key: "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY",
    deterministic_key: "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY",
    key_derivation_salt: "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT"
  }.freeze

  # Test only. Not secret: they protect nothing but fake tokens in a throwaway database.
  TEST_KEYS = {
    primary_key: "test-only-primary-key-0123456789abcdef",
    deterministic_key: "test-only-deterministic-key-0123456789",
    key_derivation_salt: "test-only-key-derivation-salt-0123456789"
  }.freeze

  # Pure: it reads nothing global, so a spec can feed it any environment. key_generator answers
  # generate_key(purpose, length) like Rails.application.key_generator. build is true while the Docker image is
  # built (SECRET_KEY_BASE_DUMMY), when production has no keys yet and none are used.
  def self.resolve(env:, rails_env:, key_generator:, build: false)
    from_env = VARIABLES.transform_values { |name| env[name].to_s.strip }
    case rails_env.to_s
    when "test" then TEST_KEYS
    when "production" then build ? derived(key_generator) : required!(from_env)
    else from_env.values.all?(&:present?) ? from_env : derived(key_generator)
    end
  end

  def self.required!(from_env)
    blank = VARIABLES.select { |key, _name| from_env[key].blank? }.values
    raise "Set #{blank.join(', ')} (bin/rails db:encryption:init makes them). Production never starts without them." if blank.any?

    from_env
  end

  def self.derived(key_generator)
    VARIABLES.keys.to_h { |key| [ key, key_generator.generate_key("days-since/active-record-encryption/#{key}", 32).unpack1("H*") ] }
  end
end

keys = ActiveRecordEncryptionKeys.resolve(
  env: ENV, rails_env: Rails.env, key_generator: Rails.application.key_generator, build: ENV["SECRET_KEY_BASE_DUMMY"].present?
)
Rails.application.config.active_record.encryption.primary_key = keys[:primary_key]
Rails.application.config.active_record.encryption.deterministic_key = keys[:deterministic_key]
Rails.application.config.active_record.encryption.key_derivation_salt = keys[:key_derivation_salt]
# A column that is not encrypted yet is an error, never silently read as plain text (I-08).
Rails.application.config.active_record.encryption.support_unencrypted_data = false
