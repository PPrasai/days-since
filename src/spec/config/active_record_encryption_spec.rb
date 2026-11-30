require "rails_helper"

# SPEC section 5.3 and sprint CAP-002 resolution 11: where the Active Record encryption keys come from.
RSpec.describe ActiveRecordEncryptionKeys do
  let(:generator_a) { ActiveSupport::KeyGenerator.new("secret-key-base-a") }
  let(:generator_b) { ActiveSupport::KeyGenerator.new("secret-key-base-b") }
  let(:names) { described_class::VARIABLES.values }
  let(:full_env) { names.to_h { |name| [ name, "value-of-#{name}" ] } }

  def resolve(env: {}, rails_env: "production", generator: generator_a, **options)
    described_class.resolve(env: env, rails_env: rails_env, key_generator: generator, **options)
  end

  it "stops a production boot with a blank variable, naming it and nothing else" do
    names.each do |name|
      env = full_env.merge(name => "  ")
      expect { resolve(env: env) }.to raise_error(RuntimeError) do |error|
        expect(error.message).to include(name)
        expect(error.message).not_to include("value-of")
      end
    end
    expect { resolve(env: {}) }.to raise_error(RuntimeError, /#{names.join('.*')}/)
  end

  it "uses the three variables in production, and the build placeholder only while the image is built" do
    expect(resolve(env: full_env).values).to eq(names.map { |name| "value-of-#{name}" })
    expect(resolve(env: {}, build: true).values).to all(match(/\A\h{64}\z/))
  end

  it "uses the variables in development when all three are set, else keys derived from the checkout's own secret" do
    expect(resolve(env: full_env, rails_env: "development").values).to eq(full_env.values)

    derived = resolve(env: full_env.except(names.first), rails_env: "development")
    expect(derived.values).to all(match(/\A\h{64}\z/))
    expect(derived.values.uniq.size).to eq(3)
    expect(derived).to eq(resolve(env: {}, rails_env: "development"))
    expect(derived).not_to eq(resolve(env: {}, rails_env: "development", generator: generator_b))
  end

  it "uses fixed throwaway keys in test, whatever the environment says" do
    expect(resolve(env: full_env, rails_env: "test")).to eq(described_class::TEST_KEYS)
  end

  it "has no key written in development.rb or production.rb, and no other long literal in the initializer" do
    %w[development production].each do |name|
      text = File.read(Rails.root.join("config/environments/#{name}.rb"))
      expect(text).not_to match(/encryption/i)
      expect(text).not_to match(/\h{32,}/)
    end
    source = File.read(Rails.root.join("config/initializers/active_record_encryption.rb"))
    literals = source.scan(/"[^"\s]{24,}"/).reject { |literal| literal.include?("test-only") || literal.include?("ACTIVE_RECORD") || literal.include?("days-since/") }
    expect(literals).to eq([])
  end

  it "has the test keys applied to Active Record, with unencrypted data refused" do
    expect(ActiveRecord::Encryption.config.primary_key).to eq(described_class::TEST_KEYS[:primary_key])
    expect(ActiveRecord::Encryption.config.support_unencrypted_data).to be(false)
  end
end
