require "timeout"

# Runs one check from the manifest, stores the CheckRun and lets the recorder open, keep or close the incident
# (CON-days-since-003 section 1.2). Scheduled by Solid Queue from config/recurring.yml, or run by hand with
# bin/rails canary:run[id]. There is no retry_on: a failed run is a result, and the next schedule tick is the retry
# (sprint review, resolution 6).
#
# This is where the rows get written: CheckRun and Incident never name services themselves. The CheckRun is saved
# before the recorder runs, so a recorder failure raises out of the job and still leaves the run on record.
class RunCheckJob < ApplicationJob
  queue_as :default

  # The check keeps its own deadline and stops starting calls in time. This is the backstop above it (resolution 7).
  BACKSTOP_GRACE_S = 5

  def perform(check_id)
    manifest_check = Canary::Manifest.check(check_id)
    started = Time.current
    result = run(manifest_check)
    check_run = CheckRun.create!(
      check_id: check_id, status: result.status, evidence: result.evidence, ran_at: started,
      duration_ms: ((Time.current - started) * 1000).round
    )
    Canary::IncidentRecorder.record(check_run)
    check_run
  end

  private

  # A check that raises is an error result, never a lost run. Only our own class name is kept, never the message.
  def run(manifest_check)
    Timeout.timeout(manifest_check.timeout_s + BACKSTOP_GRACE_S) do
      manifest_check.check_class.new(timeout_s: manifest_check.timeout_s).call
    end
  rescue Timeout::Error
    error_result("Timeout::Error", "timeout_s" => manifest_check.timeout_s)
  rescue Kit::NotConnected => e
    error_result(e.class.name, "reason" => "not_connected")
  rescue StandardError => e
    error_result(e.class.name)
  end

  def error_result(error_class, extra = {})
    Canary::Checks::Base::Result.new(status: "error", evidence: extra.merge("error_class" => error_class))
  end
end
