require "json_schemer"

# Shared by the board specs (Slice 5): plain rows that look like an Incident and a CheckRun but touch no database,
# the three contract schemas loaded once, and the one time pattern CON-days-since-003 section 1 shows.
module BoardHelpers
  # Answers every reader Board::Summary asks an incident for. state and ttf_minutes are worked out the way
  # Incident works them out, so a spec row and a stored row behave the same.
  IncidentRow = Struct.new(
    :id, :check_id, :title, :cause, :opened_at, :closed_at, :human_minutes, :found_while_building,
    :note, :github_issue_url, :evidence, keyword_init: true
  ) do
    def state = closed_at ? "closed" : "open"
    def ttf_minutes = closed_at && ((closed_at - opened_at) / 60).floor
  end

  RunRow = Struct.new(:check_id, :status, :ran_at, :duration_ms, keyword_init: true)
  CheckRow = Struct.new(:id, :priority, keyword_init: true)

  # The six checks of the shipped manifest, as plain rows, in manifest order.
  MANIFEST_ORDER = [
    [ "contract_drift", "must" ], [ "webhook_round_trip", "must" ], [ "signature_replay", "must" ],
    [ "token_health", "must" ], [ "milestone_correctness", "must" ], [ "rate_budget", "should" ]
  ].freeze

  # CON-days-since-003 section 1: ISO-8601 UTC, whole seconds, a Z suffix.
  TIME_FORMAT = /\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z/

  def board_checks
    MANIFEST_ORDER.map { |id, priority| CheckRow.new(id: id, priority: priority) }
  end

  def board_incident(id:, cause:, opened_at:, closed_at: nil, **rest)
    IncidentRow.new(
      id: id, check_id: "token_health", title: "Incident #{id}", cause: cause, opened_at: opened_at, closed_at: closed_at,
      human_minutes: nil, found_while_building: false, note: "note #{id}", github_issue_url: nil, evidence: {}, **rest
    )
  end

  def build_summary(now:, launch_date: Date.new(2026, 11, 30), incidents: [], checks: board_checks, latest_runs: {}, connection: nil)
    Board::Summary.new(now: now, launch_date: launch_date, checks: checks, incidents: incidents, latest_runs: latest_runs, connection: connection)
  end

  def self.schema(name)
    @schemas ||= {}
    @schemas[name] ||= JSONSchemer.schema(Rails.root.join("config/contracts/#{name}.schema.json"))
  end

  def board_json_problems(body) = BoardHelpers.schema("board_json").validate(body).map { |e| "#{e['data_pointer']}: #{e['error']}" }
  def incident_problems(item) = BoardHelpers.schema("incident").validate(item).map { |e| "#{e['data_pointer']}: #{e['error']}" }
end

RSpec.configure { |config| config.include BoardHelpers }
