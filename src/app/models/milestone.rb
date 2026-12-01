# A subscriber total that crossed one of the manifest thresholds (AS section 4, CON-days-since-003 section 2.4).
# created_at is the milestone's time (when we recorded it); tagged_at is when Kit said the tag was applied, and stays
# nil until then. The unique index on (kit_connection_id, threshold) is what makes a repeated event a no-op. There is no
# belongs_to: the connection lives in another SQLite file. A model never names a service (spec/architecture/boundaries_spec.rb),
# so who writes rows is told in app/services/milestones/detector.rb and app/jobs/tag_milestone_job.rb, not here.
class Milestone < ApplicationRecord
  validates :threshold, numericality: { only_integer: true, greater_than: 0 }
  validates :kit_connection_id, :kit_subscriber_id, presence: true

  scope :untagged, -> { where(tagged_at: nil) }
end
