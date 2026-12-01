# Runs the handlers for events that Webhooks::Ingest stored (CON-days-since-002 section 2.2).
# perform takes Kit event ids. An event is marked processed only after its handlers return, so a handler
# that raises leaves it (and every later event) unprocessed, and the job lands in the Solid Queue failed table.
# A re-run handles only the rows that are still unprocessed, which is also what makes the retry safe: Kit answering 429 or
# 5xx to the milestone detector retries the job (KitRetry, four tries in all, CON-days-since-001 section 7). Any other
# error is not retried, so it stays visible in the failed table.
class ProcessDeliveryJob < ApplicationJob
  include KitRetry

  # Webhooks::Ingest enqueues inside its insert transaction so a failed enqueue rolls the rows back.
  # Never defer the enqueue to after the commit (a spec asserts this).
  self.enqueue_after_transaction_commit = false

  def perform(event_ids)
    rows = WebhookEvent.where(kit_event_id: event_ids, processed_at: nil).index_by(&:kit_event_id)
    unknown_types = Set.new

    event_ids.uniq.filter_map { |id| rows[id] }.each do |event|
      handle(event, unknown_types)
      event.update!(processed_at: Time.current)
    end
  end

  private

  def handle(event, unknown_types)
    case event.event_type
    when "subscriber.created"
      Milestones::Detector.call(event)
      Canary::RoundTrip.observe(event)
    when "subscriber.tag_added"
      # Recorded only. Seen in SPK-days-since-001, not subscribed on the endpoint.
    else
      logger.info("webhook event type #{event.event_type.inspect} has no handler") if unknown_types.add?(event.event_type)
    end
  end
end
