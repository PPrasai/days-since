module Webhooks
  # Owns the WebhookEvent table. Stores one row per event id, insert-or-skip, then enqueues one
  # ProcessDeliveryJob with the ids that were new (CON-days-since-002 section 1, steps 4 and 5).
  module Ingest
    Result = Data.define(:received, :duplicates)
    STALE_AFTER = 5.minutes

    # delivery is a parsed body that already passed Webhooks::Shapes::DELIVERY.
    def self.call(delivery)
      events = delivery.fetch("events")
      rows = events.uniq { |event| event["id"] }.map { |event| row_for(event, delivery["delivery_id"]) }

      # Insert and enqueue succeed or fail together. The queue is a separate SQLite file, so this is not one
      # database transaction across both, but an enqueue that raises rolls the rows back: Kit's retry then
      # finds no rows and tries again, instead of finding duplicates that no job will ever process.
      # requires_new makes it a real (save)point even when a caller already holds a transaction.
      new_ids = WebhookEvent.transaction(requires_new: true) do
        inserted = WebhookEvent.insert_all(rows, unique_by: :kit_event_id, returning: %w[kit_event_id]).rows.flatten
        to_run = inserted + stale_unprocessed(rows.map { |row| row[:kit_event_id] } - inserted)
        ProcessDeliveryJob.perform_later(to_run) if to_run.any?
        inserted
      end

      Result.new(received: new_ids.size, duplicates: events.size - new_ids.size)
    end

    # Ids we already had that are still unprocessed after STALE_AFTER: their first job was lost or never ran,
    # so a delivery that repeats them queues them again. A fresh one may still be waiting in the queue.
    def self.stale_unprocessed(seen_ids)
      return [] if seen_ids.empty?

      WebhookEvent.where(kit_event_id: seen_ids, processed_at: nil).where(created_at: ..STALE_AFTER.ago).pluck(:kit_event_id)
    end
    private_class_method :stale_unprocessed

    def self.row_for(event, delivery_id)
      {
        kit_event_id: event["id"],
        delivery_id: delivery_id,
        event_type: event["type"],
        kit_created_at: parse_time(event["created"]),
        subscriber_id: event.dig("data", "subscriber", "id")
      }
    end
    private_class_method :row_for

    # The schema allows any string for created, so a value that is not ISO 8601 becomes nil, not an error.
    def self.parse_time(value)
      Time.iso8601(value)
    rescue ArgumentError
      nil
    end
    private_class_method :parse_time
  end
end
