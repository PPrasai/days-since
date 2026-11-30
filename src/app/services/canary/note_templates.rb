module Canary
  # Builds the public title and note of an incident from the failing CheckRun (CON-days-since-003 section 2.2).
  # No LLM and no network: plain string templates. The frame is fixed; only the summary differs per check.
  # The summaries read ids, statuses and paths from the evidence, and never a free-text exception message.
  # The model masks the result again on save (Evidence.mask), so this is not the only line of defence.
  module NoteTemplates
    FRAME = "%<check_id>s failed at %<opened_at>s: %<summary>s. Evidence below. Cause not yet classified.".freeze

    def self.note(check_run)
      format(FRAME, check_id: check_run.check_id, opened_at: check_run.ran_at.utc.iso8601, summary: summary(check_run))
    end

    def self.title(check_run)
      evidence = check_run.evidence || {}
      return "#{check_run.check_id} could not run" if check_run.status == "error"

      case check_run.check_id
      when "contract_drift" then "#{drifted_ids(evidence).to_sentence} changed"
      when "webhook_round_trip" then round_trip_title(evidence)
      when "signature_replay" then "Webhook signature check answered the wrong status"
      when "rate_budget" then "Kit call rate is too high"
      else "#{check_run.check_id} failed"
      end
    end

    def self.summary(check_run)
      evidence = check_run.evidence || {}
      return "the check could not run: #{evidence['error_class'] || 'unknown error'}" if check_run.status == "error"

      case check_run.check_id
      when "contract_drift" then drift_summary(evidence)
      when "webhook_round_trip" then round_trip_summary(evidence)
      when "signature_replay" then replay_summary(evidence)
      when "rate_budget" then "peak #{evidence['peak_per_minute']} Kit calls in one minute, limit 300"
      else "the #{check_run.check_id} check reported #{check_run.status}"
      end
    end
    private_class_method :summary

    def self.drifted_ids(evidence)
      Array(evidence["endpoints"]).select { |e| e["result"] == "drift" }.map { |e| e["id"] }
    end
    private_class_method :drifted_ids

    def self.drift_summary(evidence)
      drifted = Array(evidence["endpoints"]).select { |e| e["result"] == "drift" }
      "Kit's #{drifted.map { |e| e['id'] }.to_sentence} response is missing or changed #{drifted.flat_map { |e| e['paths'] }.join(', ')}"
    end
    private_class_method :drift_summary

    def self.round_trip_title(evidence)
      case evidence["failure"]
      when "no_event" then "No webhook within #{evidence['wait_seconds']} s"
      when "endpoint_not_active" then "Webhook endpoint is #{evidence['endpoint_status']}"
      when "endpoint_missing" then "Webhook endpoint is not listed"
      when "rejected" then "Kit refused the canary subscriber"
      else "webhook_round_trip failed"
      end
    end
    private_class_method :round_trip_title

    def self.round_trip_summary(evidence)
      case evidence["failure"]
      when "no_event" then "no subscriber.created for subscriber #{evidence['subscriber_id']} within #{evidence['wait_seconds']} s"
      when "endpoint_not_active" then "endpoint #{evidence['endpoint_id']} is #{evidence['endpoint_status']}"
      when "endpoint_missing" then "endpoint #{evidence['endpoint_id']} is not listed"
      when "rejected" then "Kit refused the canary subscriber with HTTP #{evidence['http_status']}"
      else "the webhook round trip failed"
      end
    end
    private_class_method :round_trip_summary

    def self.replay_summary(evidence)
      statuses = Array(evidence["probes"]).map { |probe| probe["status"] }
      "our webhook endpoint answered #{statuses.join(', ')}, expected 401, 401, 401, 200"
    end
    private_class_method :replay_summary
  end
end
