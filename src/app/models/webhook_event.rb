# One Kit event we have received (AS section 4). It holds ids, the type and timestamps only.
# The unique index on kit_event_id is what makes a retried event a no-op (QA-03).
# Models never name services (spec/architecture/boundaries_spec.rb), so who writes the rows is told in
# app/services/webhooks/ingest.rb, not here.
class WebhookEvent < ApplicationRecord
  validates :kit_event_id, :event_type, presence: true
end
