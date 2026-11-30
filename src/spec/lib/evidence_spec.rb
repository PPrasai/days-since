require "rails_helper"

# AS section 4 and SPEC section 5.4: Evidence.mask. Everything stored or shown as evidence passes through it.
RSpec.describe Evidence do
  def mask(value) = described_class.mask(value)

  describe "emails" do
    it "masks an email in a string" do
      expect(mask("Kit said bob.smith+test@mail.example.org is invalid")).to eq("Kit said x@example.com is invalid")
    end

    it "masks an email in a nested hash value, an array and a hash key" do
      masked = mask("list" => [ "a@b.co", { "who" => "c@d.io" } ], "e@f.com" => "x")

      expect(masked).to eq("list" => [ "x@example.com", { "who" => "x@example.com" } ], "x@example.com" => "x")
    end

    it "masks two emails that collapse to one key without raising" do
      expect(mask("a@b.co" => 1, "c@d.co" => 2).keys).to eq([ "x@example.com" ])
    end
  end

  describe "secrets" do
    it "never leaves the secret value in any of the stated forms" do
      forms = [
        "Authorization: Bearer abc123", "Bearer abc123", "api_key=abc123", "x-kit-api-key: abc123",
        "X-Kit-Api-Key: abc123", %({"secret":"abc123"}), %({"refresh_token": "abc123"}), %({"Access_Token":"abc123"})
      ]
      forms.each { |form| expect(mask(form)).not_to include("abc123"), form }
    end

    it "uses the stated replacement text" do
      expect(mask("Bearer abc123")).to eq("Bearer <redacted>")
      expect(mask("api_key=abc123&x=1")).to eq("api_key=<redacted>&x=1")
      expect(mask("X-Kit-Api-Key: abc123")).to eq("X-Kit-Api-Key: <redacted>")
    end

    it "redacts the value under a secret-like key, at any depth, whatever its type" do
      masked = mask("access_token" => "abc123", "CLIENT_SECRET" => "abc123", "nested" => { "password" => 5, "api_key" => { "a" => 1 }, "Authorization" => "abc123" })

      expect(masked).to eq(
        "access_token" => "<redacted>", "CLIENT_SECRET" => "<redacted>",
        "nested" => { "password" => "<redacted>", "api_key" => "<redacted>", "Authorization" => "<redacted>" }
      )
    end

    it "handles symbol keys" do
      expect(mask(token: "abc123", ok: 1)).to eq(token: "<redacted>", ok: 1)
    end

    it "leaves a key or value that only contains the word alone: token_health stays" do
      expect(mask("token_health" => "token_health", "tokens_seen" => 3, "mytoken" => "v")).to eq("token_health" => "token_health", "tokens_seen" => 3, "mytoken" => "v")
    end
  end

  describe "review gaps" do
    def leaks?(value, *needles) = needles.any? { |needle| mask(value).inspect.include?(needle) }

    it "masks a URL-encoded email, an upper-case email and a non-ASCII email" do
      expect(mask("GET /v4/subscribers?email_address=jo%40ex.com")).not_to include("jo%40", "ex.com")
      expect(mask("JOHN@EXAMPLE.COM")).to eq("x@example.com")
      expect(mask("jöhn@exämple.com")).to eq("x@example.com")
    end

    it "masks secret-looking name=value pairs in query and form text" do
      expect(mask("https://x/cb?access_token=SEKRETVALUE1&code=ok")).not_to include("SEKRETVALUE1")
      expect(mask("client_secret=SEKRETVALUE2")).to eq("client_secret=<redacted>")
      expect(mask("password=SEKRETVALUE3&x=1")).to eq("password=<redacted>&x=1")
    end

    it "masks Bearer in any case and Authorization: Basic" do
      expect(mask("authorization: bearer SEKRETVALUE4")).not_to include("SEKRETVALUE4")
      expect(mask("Authorization: Basic YWRtaW46ZGV2ZGV2ZGV2")).to eq("Authorization: Basic <redacted>")
      expect(mask("Authorization: SEKRETVALUE9 trailing")).not_to include("SEKRETVALUE9")
    end

    it "masks a secret inside JSON that is itself inside a JSON string (escaped quotes)" do
      nested = { "body" => { "api_secret" => "SEKRETVALUE5" }.to_json }.to_json
      expect(nested).to include('\"api_secret\"')
      expect(mask(nested)).not_to include("SEKRETVALUE5")
      expect(mask(%({"token": 12345678}))).not_to include("12345678")
    end

    it "treats camelCase and header-style hash keys as secret keys" do
      masked = mask("accessToken" => "SEKRETVALUE6", "X-Kit-Api-Key" => "SEKRETVALUE7", "refresh_token_value" => "SEKRETVALUE8", "apiKey" => "q")

      expect(masked.values).to all(eq("<redacted>"))
    end

    it "masks Symbols, as values and as keys" do
      expect(mask(a: :"jo@ex.com")).to eq(a: :"x@example.com")
      expect(mask(token: :abc)).to eq(token: "<redacted>")
      expect(mask("jo@ex.com": 1)).to eq("x@example.com": 1)
    end

    it "masks a signature header and a plain-text token" do
      expect(mask("X-Kit-Signature: t=1,v1=abcdef0123456789")).not_to include("abcdef0123")
      expect(mask("the token tok_abc123def was rejected")).not_to include("tok_abc123def")
      expect(mask("token health is ok")).to eq("token health is ok")
    end

    it "stays idempotent on every gap case" do
      cases = [ "a?email_address=jo%40ex.com", "jöhn@exämple.com", "x?access_token=ZZ9&y=1", "Authorization: Basic QQ9", %({"body":"{\\"api_secret\\":\\"ZZ9\\"}"}), "token tok_abc123def" ]
      cases.each { |c| once = mask(c); expect(mask(once)).to eq(once), c }
    end
  end

  describe "everything else" do
    it "leaves numbers, booleans, nil and plain text alone" do
      value = { "n" => 1, "f" => 1.5, "t" => true, "z" => nil, "s" => "plain text 200 OK" }

      expect(mask(value)).to eq(value)
      expect(mask(42)).to eq(42)
      expect(mask(nil)).to be_nil
    end

    it "does not change its input" do
      input = { "a" => [ "b@c.de" ] }.freeze

      expect { mask(input) }.not_to raise_error
      expect(input).to eq("a" => [ "b@c.de" ])
    end

    it "is idempotent" do
      input = { "k" => "Bearer abc123 and a@b.co and api_key=zzz", "token" => "q", "list" => [ "x@example.com" ] }

      once = mask(input)
      expect(mask(once)).to eq(once)
    end
  end

  describe "property: random text", :property do
    it "never leaves an email other than x@example.com, or a planted token, in 250 generated texts" do
      rng = Random.new(1)
      words = %w[error status plan on_trial subscriber at the and 422 Kit said ok id]
      emails = ->(r) { "#{(0...r.rand(1..8)).map { ("a".."z").to_a[r.rand(26)] }.join}#{[ ".", "+", "-", "_" ].sample(random: r)}u#{r.rand(99)}@#{%w[mail.com a-b.org x.io].sample(random: r)}" }
      token = ->(r) { "tk#{r.rand(10**9)}Z" }
      leftover_email = /[\w.+\-]+@[\w\-]+(\.[\w\-]+)+/

      250.times do |n|
        planted = []
        parts = Array.new(rng.rand(1..12)) do
          case rng.rand(5)
          when 0 then emails.call(rng)
          when 1 then (planted << token.call(rng)).then { "Bearer #{planted.last}" }
          when 2 then (planted << token.call(rng)).then { "api_key=#{planted.last}" }
          when 3 then (planted << token.call(rng)).then { "X-Kit-Api-Key: #{planted.last}" }
          else words.sample(random: rng)
          end
        end
        text = parts.join(rng.rand(2).zero? ? " " : ", ")

        masked = mask("note" => text, "list" => [ text ])
        flat = JSON.generate(masked)

        expect(flat.scan(leftover_email).size).to eq(flat.scan("x@example.com").size), "case #{n}"
        planted.each { |t| expect(flat).not_to include(t), "case #{n}" }
        expect(mask(masked)).to eq(masked), "case #{n} not idempotent"
      end
    end
  end
end
