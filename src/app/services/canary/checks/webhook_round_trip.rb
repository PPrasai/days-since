module Canary
  module Checks
    # Proves the whole inbound path (CON-days-since-003 section 1.1, sprint review resolution 8):
    #   1. read the Kit webhook endpoint list and judge endpoint KIT_WEBHOOK_ENDPOINT_ID (active, or fail),
    #   2. refuse to go on when CANARY_EMAIL_TEMPLATE is unset or has no {n} (error, nothing is created),
    #   3. create one canary subscriber in Kit,
    #   4. poll WebhookEvent every 2 s, up to 120 s, for subscriber.created with that subscriber id.
    # A WebhookEvent row is the proof, so this works across processes. The email is built from the template, sent
    # once and never kept: evidence holds ids, statuses and times only.
    class WebhookRoundTrip < Base
      WAIT_SECONDS = 120
      POLL_SECONDS = 2
      FIRST_NAME = "Canary".freeze

      def perform
        endpoint_id = ENV["KIT_WEBHOOK_ENDPOINT_ID"].to_s.strip
        return not_configured("KIT_WEBHOOK_ENDPOINT_ID") if endpoint_id.empty?

        evidence = { "endpoint_id" => endpoint_id.to_i }
        listed = kit_client.webhook_endpoints.fetch("webhook_endpoints").find { |e| e["id"] == endpoint_id.to_i }
        return fail_with(evidence.merge("failure" => "endpoint_missing")) unless listed

        evidence["endpoint_status"] = listed["status"]
        return fail_with(evidence.merge("failure" => "endpoint_not_active")) unless listed["status"] == "active"

        template = ENV["CANARY_EMAIL_TEMPLATE"].to_s.strip
        return not_configured("CANARY_EMAIL_TEMPLATE", evidence) unless template.include?("{n}")
        return error_with("TimeBudget", evidence) unless time_for?(KIT_CALL_BUDGET_S + WAIT_SECONDS)

        create_and_wait(template, evidence)
      rescue Kit::Error => e
        error_with(e.class.name, (evidence || {}).merge(kit_failure(e).except("error_class")))
      end

      private

      def create_and_wait(template, evidence)
        email = template.gsub("{n}", @started_at.to_i.to_s)
        subscriber_id = kit_client.create_subscriber(email: email, first_name: FIRST_NAME).dig("subscriber", "id")
        evidence = evidence.merge("subscriber_id" => subscriber_id)
        waited = wait_for_event(subscriber_id)
        return pass(evidence.merge("wait_seconds" => waited)) if waited

        fail_with(evidence.merge("failure" => "no_event", "wait_seconds" => WAIT_SECONDS))
      rescue Kit::Unprocessable
        fail_with(evidence.merge("failure" => "rejected", "http_status" => 422))
      end

      # Seconds waited when the event showed up, or nil after WAIT_SECONDS.
      def wait_for_event(subscriber_id)
        waited = 0
        while waited < WAIT_SECONDS
          sleeper.call(POLL_SECONDS)
          waited += POLL_SECONDS
          return waited if event_seen?(subscriber_id)
        end
        nil
      end

      # Only an event that arrived after this run started counts, so an older canary cannot vouch for this one.
      def event_seen?(subscriber_id)
        WebhookEvent.where(event_type: "subscriber.created", subscriber_id: subscriber_id, created_at: @started_at..).exists?
      end

      def not_configured(setting, evidence = {})
        error_with("NotConfigured", evidence.merge("setting" => setting, "reason" => "not configured here"))
      end
    end
  end
end
