require "timeout"

module Canary
  module Checks
    # Calls the five Kit GET endpoints once each and compares every answer with its schema (CON-days-since-003
    # section 1.1, I-05). A schema is a lower bound, so a new field is not drift; a missing or retyped one is.
    #
    # Status (sprint review, resolution 6): fail if any endpoint drifted, else error if any call failed or was
    # not reached, else pass. Drift beats error. No retries: one call per endpoint per run. Evidence keeps ids,
    # statuses and JSON paths only, never a value.
    class ContractDrift < Base
      # The call for each GET endpoint id in the manifest. The manifest refuses a GET endpoint with no entry here.
      CALLS = {
        "kit.account.get" => ->(client) { client.account },
        "kit.subscribers.list" => ->(client) { client.subscribers },
        "kit.subscribers.list_total" => ->(client) { client.subscriber_total },
        "kit.tags.list" => ->(client) { client.tags },
        "kit.webhook_endpoints.list" => ->(client) { client.webhook_endpoints }
      }.freeze

      def perform
        endpoints = CALLS.map do |id, call|
          time_for? ? probe(id, call) : { "id" => id, "result" => "not_checked", "reason" => "time budget" }
        end
        Result.new(status: status_for(endpoints), evidence: evidence_for(endpoints))
      end

      private

      def probe(id, call)
        # Timeout is a backstop only. the client's own open and read timeouts end a call first.
        Timeout.timeout(KIT_CALL_BUDGET_S + 2) { call.call(kit_client) }
        { "id" => id, "result" => "pass", "http_status" => 200, "paths" => [] }
      rescue Kit::ShapeDrift => e
        { "id" => id, "result" => "drift", "http_status" => e.status || 200, "paths" => e.paths }
      rescue Kit::Error => e
        { "id" => id, "result" => "error" }.merge(kit_failure(e))
      rescue Timeout::Error
        { "id" => id, "result" => "error", "http_status" => nil, "error_class" => "Timeout::Error", "reason" => "timeout" }
      end

      def status_for(endpoints)
        results = endpoints.map { |e| e["result"] }
        return "fail" if results.include?("drift")

        (results & %w[error not_checked]).any? ? "error" : "pass"
      end

      def evidence_for(endpoints)
        evidence = { "endpoints" => endpoints }
        failed = endpoints.find { |e| e["result"] == "error" }
        evidence["error_class"] = failed["error_class"] if failed && status_for(endpoints) == "error"
        evidence["error_class"] ||= "TimeBudget" if status_for(endpoints) == "error"
        evidence
      end
    end
  end
end
