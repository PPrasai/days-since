require "rails_helper"

# CON-days-since-002 I-02, section 2.1 (order of checks) and section 5 (test vector).
RSpec.describe Webhooks::Signature do
  let(:body) { created_raw_body }
  let(:t) { 1_795_961_459 }
  let(:vector) { "t=1795961459,v1=5294329f72824611230578634b0c77b35fa66d62019c3afbb67fd715c41e334d" }

  def verify(header, raw_body = body, now: t)
    described_class.verify(header: header, raw_body: raw_body, now: now)
  end

  it "has a sign_delivery helper that reproduces the CON-002 section 5 vector" do
    expect(body.bytesize).to eq(307)
    expect(sign_delivery(body, secret: "test_webhook_secret", t: t)).to eq(vector)
  end

  it "signs: .sign reproduces the section 5 vector, byte for byte (Slice 4 signature_replay uses it)" do
    expect(described_class.sign(body, t: t, secret: "test_webhook_secret")).to eq(vector)
  end

  it "signs so that verify accepts it, and never signs with a blank secret" do
    expect(verify(described_class.sign(body, t: t, secret: "another_secret"))).to eq(:bad_signature)
    expect(verify(described_class.sign(body, t: t, secret: "test_webhook_secret"))).to eq(:ok)
    expect { described_class.sign(body, t: t, secret: "") }.to raise_error(ArgumentError, /secret/)
    expect { described_class.sign(body, t: t, secret: nil) }.to raise_error(ArgumentError, /secret/)
  end

  it "verifies the section 5 vector" do
    expect(verify(vector)).to eq(:ok)
  end

  it "rejects a 1-byte change to the body, to t, and to the secret" do
    expect(verify(vector, body.sub("Canary2", "Canary3"))).to eq(:bad_signature)
    changed_t = vector.sub("t=1795961459", "t=1795961460")
    expect(verify(changed_t)).to eq(:bad_signature)
    expect(verify(sign_delivery(body, secret: "test_webhook_secreT", t: t))).to eq(:bad_signature)
  end

  describe "malformed headers" do
    hex64 = "5294329f72824611230578634b0c77b35fa66d62019c3afbb67fd715c41e334d"
    {
      "v0 scheme" => "t=1795961459,v0=#{hex64}",
      "uppercase hex" => "t=1795961459,v1=#{hex64.upcase}",
      "redacted capture" => "t=1795961459,v1=<original redacted>",
      "63 hex chars" => "t=1795961459,v1=#{hex64[0, 63]}",
      "65 hex chars" => "t=1795961459,v1=#{hex64}0",
      "missing t" => "v1=#{hex64}",
      "t of 8 digits" => "t=17959614,v1=#{hex64}",
      "t of 12 digits" => "t=179596145900,v1=#{hex64}",
      "trailing newline" => "t=1795961459,v1=#{hex64}\n",
      "empty string" => "",
      "nil" => nil
    }.each do |label, header|
      it "gives bad_signature for #{label}, without raising" do
        expect(verify(header)).to eq(:bad_signature)
      end
    end

    it "matches the pattern in the contract's WEBHOOK_SIGNATURE_HEADER schema" do
      schema = JSON.parse(Rails.root.join("config/contracts/webhook_signature_header.schema.json").read)
      expect(schema["pattern"]).to eq('^t=[0-9]{9,11},v1=[0-9a-f]{64}$')
    end

    it "gives bad_signature, not stale, when a malformed header also has an old t (row 2 before row 3)" do
      header = "t=#{t - 400},v1=#{'a' * 63}"
      expect(verify(header)).to eq(:bad_signature)
    end
  end

  it "signs the exact digits of t from the header, so a t with a leading zero verifies when the sender signed those digits" do
    digits = "01795961459" # 11 digits, matches the header pattern, and is not what t.to_i prints
    header = "t=#{digits},v1=#{OpenSSL::HMAC.hexdigest('SHA256', 'test_webhook_secret', "#{digits}.#{body}")}"

    expect(verify(header)).to eq(:ok)
  end

  describe "the 300 s window" do
    it "accepts exactly 300 s old and exactly 300 s ahead" do
      expect(verify(sign_delivery(body, t: t), now: t + 300)).to eq(:ok)
      expect(verify(sign_delivery(body, t: t), now: t - 300)).to eq(:ok)
    end

    it "gives stale at 301 s either way" do
      expect(verify(sign_delivery(body, t: t), now: t + 301)).to eq(:stale)
      expect(verify(sign_delivery(body, t: t), now: t - 301)).to eq(:stale)
    end

    it "checks the timestamp before the hash, so a stale delivery with a wrong v1 is stale" do
      header = "t=#{t},v1=#{'0' * 64}"
      expect(verify(header, now: t + 301)).to eq(:stale)
      expect(ActiveSupport::SecurityUtils).not_to receive(:secure_compare)
      verify(header, now: t + 301)
    end
  end

  it "compares through ActiveSupport::SecurityUtils.secure_compare" do
    expect(ActiveSupport::SecurityUtils).to receive(:secure_compare).at_least(:once).and_call_original
    expect(verify(vector)).to eq(:ok)
  end

  describe "secret rotation" do
    it "accepts a v1 made with the previous secret while KIT_WEBHOOK_SECRET_PREVIOUS is set" do
      ENV["KIT_WEBHOOK_SECRET_PREVIOUS"] = "old_webhook_secret"
      expect(verify(sign_delivery(body, secret: "old_webhook_secret", t: t))).to eq(:ok)
      expect(verify(sign_delivery(body, secret: "third_secret", t: t))).to eq(:bad_signature)
      expect(verify(vector)).to eq(:ok)
    end

    it "rejects a previous-secret signature when PREVIOUS is unset or blank" do
      header = sign_delivery(body, secret: "old_webhook_secret", t: t)
      expect(verify(header)).to eq(:bad_signature)
      ENV["KIT_WEBHOOK_SECRET_PREVIOUS"] = ""
      expect(verify(header)).to eq(:bad_signature)
    end
  end

  describe "an empty secret never verifies" do
    it "rejects everything when KIT_WEBHOOK_SECRET is unset or blank, even a delivery signed with the empty string" do
      forged = sign_delivery(body, secret: "", t: t)
      [ nil, "", "   " ].each do |value|
        value.nil? ? ENV.delete("KIT_WEBHOOK_SECRET") : ENV["KIT_WEBHOOK_SECRET"] = value
        expect(verify(forged)).to eq(:bad_signature)
        expect(verify(vector)).to eq(:bad_signature)
      end
    end

    it "does not accept a blank previous secret" do
      ENV["KIT_WEBHOOK_SECRET_PREVIOUS"] = ""
      expect(verify(sign_delivery(body, secret: "", t: t))).to eq(:bad_signature)
    end
  end
end
