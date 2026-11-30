require "net/http"
require "openssl"

module Canary
  module Checks
    # Posts four deliveries to our own /webhooks/kit and checks each answer (CON-days-since-003 section 1.1,
    # sprint review resolution 9). The body is the real captured Kit delivery (config/canary/subscriber_created.raw.json,
    # a byte copy guarded by a spec):
    #   forged    well-formed header, wrong signature          expect 401
    #   stale     correct signature, t 310 s old               expect 401
    #   replayed  correct signature, t 600 s old               expect 401
    #   fresh     correct signature, now                       expect 200
    # No Kit call and no token. This file is the only one in app/ allowed to use Net::HTTP (boundaries_spec).
    # Evidence lists each probe's status and the "error" code from the JSON answer, never a body.
    class SignatureReplay < Base
      OPEN_TIMEOUT = 2 # seconds to connect
      READ_TIMEOUT = 5 # seconds to wait for the answer
      PROBE_BUDGET_S = OPEN_TIMEOUT + READ_TIMEOUT
      BODY_PATH = Rails.root.join("config/canary/subscriber_created.raw.json")
      DELIVERY_ID = "19473722".freeze # the id in the capture; the controller only logs it
      PROBES = [
        { name: "forged", age: 0, expect: 401 },
        { name: "stale", age: 310, expect: 401 },
        { name: "replayed", age: 600, expect: 401 },
        { name: "fresh", age: 0, expect: 200 }
      ].freeze

      def perform
        base = ENV["PUBLIC_BASE_URL"].to_s.strip
        return not_configured("PUBLIC_BASE_URL") if base.empty?

        secret = ENV["KIT_WEBHOOK_SECRET"].to_s.strip
        return not_configured("KIT_WEBHOOK_SECRET") if secret.empty?

        uri = URI.join(base.end_with?("/") ? base : "#{base}/", "webhooks/kit")
        body = BODY_PATH.binread
        now = clock.call.to_i
        probes = []
        PROBES.each do |probe|
          unless time_for?(PROBE_BUDGET_S)
            probes << { "name" => probe[:name].to_s, "status" => nil, "error" => "time budget" }
            next
          end
          probes << send_probe(uri, body, probe, header_for(probe, body, now, secret))
        end
        judge(probes)
      end

      private

      def not_configured(setting)
        error_with("NotConfigured", "setting" => setting, "reason" => "not configured here")
      end

      def header_for(probe, body, now, secret)
        t = now - probe[:age]
        return "t=#{t},v1=#{'0' * 64}" if probe[:name] == "forged"

        Webhooks::Signature.sign(body, t: t, secret: secret)
      end

      # One POST. A connection problem becomes a probe with no status and the exception class, never the message.
      def send_probe(uri, body, probe, signature)
        response = post(uri, body, signature)
        { "name" => probe[:name], "status" => response.code.to_i, "error" => error_code(response.body), "expect" => probe[:expect] }
      rescue SystemCallError, Net::OpenTimeout, Net::ReadTimeout, IOError, OpenSSL::SSL::SSLError, SocketError => e
        { "name" => probe[:name], "status" => nil, "error" => nil, "failed_with" => e.class.name }
      end

      def post(uri, body, signature)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.open_timeout = OPEN_TIMEOUT
        http.read_timeout = READ_TIMEOUT
        request = Net::HTTP::Post.new(uri.request_uri)
        request["Content-Type"] = "application/json"
        request["User-Agent"] = "Kit-Webhooks/2.0"
        request["X-Kit-Delivery"] = DELIVERY_ID
        request["X-Kit-Signature"] = signature
        request.body = body
        http.request(request)
      end

      # The "error" word of our own JSON answer ("stale", "bad_signature"). Anything else is dropped.
      def error_code(text)
        code = JSON.parse(text.to_s)["error"]
        code.to_s.match?(/\A[a-z_]{1,30}\z/) ? code : nil
      rescue JSON::ParserError
        nil
      end

      def judge(probes)
        broken = probes.find { |p| p["status"].nil? || p["status"] >= 500 }
        expected = PROBES.to_h { |p| [ p[:name].to_s, p[:expect] ] }
        evidence = { "probes" => probes.map { |p| p.slice("name", "status", "error") } }
        if broken
          evidence["error_class"] = broken["failed_with"] || "UnexpectedStatus"
          return Result.new(status: "error", evidence: evidence)
        end

        wrong = probes.any? { |p| p["status"] != expected.fetch(p["name"]) }
        wrong ? fail_with(evidence) : pass(evidence)
      end
    end
  end
end
