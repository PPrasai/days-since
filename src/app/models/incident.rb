# One failure of one check (AS section 4, CON-days-since-003 section 2.1). State is not a column: an incident is
# open while closed_at is null. The partial unique index in the migration allows only one open row per check id.
# Evidence, note and title are masked in before_save, so nothing unmasked can reach the table. Models never
# name services (spec/architecture/boundaries_spec.rb): who writes the rows is told in the recorder and the
# admin controller, not here.
class Incident < ApplicationRecord
  CAUSES = %w[kit ours infra pending].freeze

  validates :check_id, :title, :opened_at, :last_failed_at, presence: true
  validates :cause, inclusion: { in: CAUSES }, allow_nil: true
  validate :cause_fits_state

  scope :open_now, -> { where(closed_at: nil) }

  before_save do
    self.evidence = Evidence.mask(evidence)
    self.note = Evidence.mask(note)
    self.title = Evidence.mask(title)
  end

  def state
    closed_at ? "closed" : "open"
  end

  # Whole minutes from opened to closed, rounded down, never below 0. Nil while the incident is open.
  def ttf_minutes
    return nil unless closed_at

    [ ((closed_at - opened_at) / 60).floor, 0 ].max
  end

  private

  # The INCIDENT schema: an open incident has no "pending" cause, a closed one always has a cause.
  def cause_fits_state
    errors.add(:cause, "cannot be pending while the incident is open") if closed_at.nil? && cause == "pending"
    errors.add(:cause, "cannot be empty once the incident is closed") if closed_at && cause.nil?
  end
end
