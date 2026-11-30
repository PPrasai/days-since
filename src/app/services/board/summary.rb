module Board
  # Everything the public board shows, worked out once per request (CON-days-since-003 sections 2 and 2.3, AS
  # section 3). The HTML page and /incidents.json both read this one object, so they cannot disagree. It only reads:
  # it never calls Kit and never writes a row.
  #
  # Summary.build loads the rows. Summary.new takes plain values and touches no database and no ENV, so the property
  # specs can run it thousands of times in memory. Incidents may be any object that answers the Incident readers.
  class Summary
    # CON-days-since-003 section 7: a cause we do not know raises, so a wrong sign is never drawn.
    class UnknownCause < StandardError; end

    Sign = Data.define(:days, :state, :reset_at)
    CheckRow = Data.define(:id, :priority, :status, :ran_at, :duration_ms)
    # One incident as the page shows it: the INCIDENT fields with real times, plus the masked evidence.
    Entry = Data.define(
      :id, :check_id, :title, :state, :cause, :opened_at, :closed_at, :ttf_minutes, :human_minutes,
      :found_while_building, :note, :github_issue_url, :evidence
    )

    # Which causes feed which sign (section 2.3): Kit surprises feed the Kit sign, ours and infra feed ours.
    SIGN_CAUSES = { kit: %w[kit], ours: %w[ours infra] }.freeze
    KNOWN_CAUSES = (SIGN_CAUSES.values.flatten + [ "pending" ]).freeze

    attr_reader :now, :launch_date, :connection

    # The rows for one request: the manifest, every incident, the latest run of each manifest check, and the
    # Kit connection state.
    def self.build(now: Time.now.utc)
      manifest = Canary::Manifest.current
      checks = manifest.checks
      new(
        now: now, launch_date: manifest.launch_date, checks: checks,
        incidents: Incident.order(opened_at: :desc, id: :desc).to_a,
        latest_runs: latest_runs(checks.map(&:id)), connection: Canary::KitAccess.connection_state
      )
    end

    # One query per manifest check, each answered by the (check_id, ran_at) index. Runs of ids the manifest does
    # not list are never read.
    def self.latest_runs(ids)
      ids.to_h { |id| [ id, CheckRun.where(check_id: id).order(ran_at: :desc, id: :desc).first ] }.compact
    end
    private_class_method :latest_runs

    def initialize(now:, launch_date:, checks:, incidents:, latest_runs:, connection:)
      @now = now
      @launch_date = launch_date
      @checks = checks
      @incidents = incidents
      @latest_runs = latest_runs
      @connection = connection_symbol(connection)
      incidents.each { |incident| check_cause!(incident) }
    end

    # { kit: Sign, ours: Sign }, by the decision table in CON-days-since-003 section 2.3.
    def signs
      @signs ||= SIGN_CAUSES.to_h { |name, causes| [ name, sign_for(causes) ] }
    end

    # One row per manifest check, in manifest order. A check with no run is never_run.
    def checks
      @checks.map do |check|
        run = @latest_runs[check.id]
        CheckRow.new(id: check.id, priority: check.priority, status: run ? run.status : "never_run", ran_at: run&.ran_at, duration_ms: run&.duration_ms)
      end
    end

    # The month block: the UTC calendar month of now, by opened_at.
    def month
      start = Time.utc(now.getutc.year, now.getutc.month, 1)
      in_month = @incidents.select { |incident| incident.opened_at >= start && incident.opened_at < start.next_month }
      {
        "label" => start.strftime("%Y-%m"),
        "incidents" => in_month.size,
        "median_ttf_minutes" => median(in_month.filter_map(&:ttf_minutes)),
        "human_minutes" => in_month.sum { |incident| incident.human_minutes || 0 }
      }
    end

    # Newest opened_at first, a tie going to the higher id, with real times and the evidence. For the page.
    def timeline
      @timeline ||= @incidents.sort_by { |incident| [ incident.opened_at, incident.id ] }.reverse.map do |incident|
        Entry.new(
          id: incident.id, check_id: incident.check_id, title: incident.title, state: incident.closed_at ? "closed" : "open",
          cause: incident.cause, opened_at: incident.opened_at, closed_at: incident.closed_at, ttf_minutes: incident.ttf_minutes,
          human_minutes: incident.human_minutes, found_while_building: incident.found_while_building, note: incident.note,
          github_issue_url: incident.github_issue_url, evidence: incident.evidence
        )
      end.freeze
    end

    # The INCIDENT objects of /incidents.json: the same order, times as text, no evidence.
    def incidents
      timeline.map do |entry|
        {
          "id" => entry.id, "check_id" => entry.check_id, "title" => entry.title, "state" => entry.state, "cause" => entry.cause,
          "opened_at" => iso(entry.opened_at), "closed_at" => iso(entry.closed_at), "ttf_minutes" => entry.ttf_minutes,
          "human_minutes" => entry.human_minutes, "found_while_building" => entry.found_while_building,
          "note" => entry.note, "github_issue_url" => entry.github_issue_url
        }
      end
    end

    # The BOARD_JSON object. Every time is whole seconds with a Z (Rails' own JSON would add milliseconds).
    def to_h
      {
        "generated_at" => iso(now),
        "launch_date" => launch_date.iso8601,
        "signs" => signs.to_h { |name, sign| [ name.to_s, { "days" => sign.days, "state" => sign.state, "reset_at" => iso(sign.reset_at) } ] },
        "checks" => checks.map do |row|
          { "id" => row.id, "priority" => row.priority, "status" => row.status, "ran_at" => iso(row.ran_at), "duration_ms" => row.duration_ms }
        end,
        "month" => month,
        "incidents" => incidents
      }
    end

    private

    def sign_for(causes)
      closed = @incidents.select { |incident| incident.closed_at && causes.include?(incident.cause) }
      reset_at = closed.map(&:closed_at).max || launch_start
      Sign.new(days: days_since(reset_at), state: investigating?(causes) ? "investigating" : "ok", reset_at: reset_at)
    end

    # C-3: an open incident nobody has classified touches both signs. C-4: an open one classified to this sign.
    def investigating?(causes)
      @incidents.any? { |incident| incident.closed_at.nil? && (incident.cause.nil? || causes.include?(incident.cause)) }
    end

    def launch_start = Time.utc(launch_date.year, launch_date.month, launch_date.day)

    # Whole UTC days, never negative.
    def days_since(reset_at) = [ (now.getutc.to_date - reset_at.getutc.to_date).to_i, 0 ].max

    # The middle value of the sorted list; two middle values give their mean, rounded down. Nil for an empty list.
    def median(values)
      return nil if values.empty?

      sorted = values.sort
      middle = sorted.size / 2
      sorted.size.odd? ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    end

    def iso(time) = time&.getutc&.iso8601

    # Only the status of the Kit connection is kept. The expiry, the baseline and the rest never reach a page.
    def connection_symbol(state)
      return :not_connected if state.nil?

      (state[:status] || state["status"]).to_s == "lost" ? :lost : :connected
    end

    def check_cause!(incident)
      return if incident.cause.nil? || KNOWN_CAUSES.include?(incident.cause)

      raise UnknownCause, "incident #{incident.id} has the cause #{incident.cause.inspect}"
    end
  end
end
