# One result of one check (AS section 4). It holds the status, the time and masked evidence, never an email or a
# response body. The evidence is masked in before_save, so no way of saving a row can skip it (not even
# save(validate: false)). Models never name services (spec/architecture/boundaries_spec.rb): who writes the rows
# is told in app/jobs/run_check_job.rb, not here.
class CheckRun < ApplicationRecord
  STATUSES = %w[pass fail error].freeze

  validates :check_id, :ran_at, presence: true
  validates :status, inclusion: { in: STATUSES }

  before_save { self.evidence = Evidence.mask(evidence) }
end
