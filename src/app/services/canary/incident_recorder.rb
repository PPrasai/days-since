module Canary
  # Turns check results into incidents, following CON-days-since-003 section 2.1 (AS section 4: this module owns
  # writes to Incident; the admin controller only sets cause and human minutes, and db/seeds.rb adds the two
  # DIS-001 entries). One call per CheckRun:
  #
  #   fail or error, nothing open   -> open a new incident (cause empty, evidence and note from this run)
  #   fail or error, one open       -> keep it, move last_failed_at
  #   pass, one open                -> close it at the run's time; an empty cause becomes "pending"
  #   pass, nothing open            -> nothing
  #   any run older than the open incident's last failure -> nothing (see older_than?)
  #
  # A closed incident is never reopened: a later failure opens a new row. The partial unique index
  # (check_id where closed_at is null) is the final guard; if another writer wins the race to open one, the
  # insert fails with RecordNotUnique and we treat it as "an open incident already exists".
  module IncidentRecorder
    # action is :opened, :kept, :closed or :none. incident is the row touched, or nil for :none.
    Result = Data.define(:action, :incident)

    def self.record(check_run)
      Incident.transaction do
        open_incident = Incident.open_now.find_by(check_id: check_run.check_id)
        if open_incident && older_than?(open_incident, check_run)
          Result.new(action: :none, incident: nil)
        elsif check_run.status == "pass"
          close(open_incident, check_run)
        elsif open_incident
          keep(open_incident, check_run)
        else
          open_new(check_run)
        end
      end
    end

    # A run that finished before the incident's latest failure (a slow run that was overtaken) is ignored. Acting
    # on it would move last_failed_at backwards or close the incident at a time before it opened, which gives a
    # negative time to fix.
    def self.older_than?(open_incident, check_run)
      check_run.ran_at < [ open_incident.opened_at, open_incident.last_failed_at ].compact.max
    end
    private_class_method :older_than?

    def self.close(open_incident, check_run)
      return Result.new(action: :none, incident: nil) unless open_incident

      open_incident.update!(closed_at: check_run.ran_at, cause: open_incident.cause || "pending")
      Result.new(action: :closed, incident: open_incident)
    end
    private_class_method :close

    def self.keep(open_incident, check_run)
      open_incident.update!(last_failed_at: check_run.ran_at)
      Result.new(action: :kept, incident: open_incident)
    end
    private_class_method :keep

    def self.open_new(check_run)
      # requires_new makes this a savepoint, so a refused insert does not poison the surrounding transaction.
      incident = Incident.transaction(requires_new: true) do
        Incident.create!(
          check_id: check_run.check_id, title: NoteTemplates.title(check_run), note: NoteTemplates.note(check_run),
          evidence: check_run.evidence, opened_at: check_run.ran_at, last_failed_at: check_run.ran_at
        )
      end
      Result.new(action: :opened, incident: incident)
    rescue ActiveRecord::RecordNotUnique
      # Someone else opened it between our lookup and our insert. Same outcome as finding it open.
      keep(Incident.open_now.find_by!(check_id: check_run.check_id), check_run)
    end
    private_class_method :open_new
  end
end
