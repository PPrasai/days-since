require "rails_helper"

# CON-days-since-003 section 2.3 (the counter table C-1 to C-5), AS QA-08, invariant I-06. Board::Summary is pure:
# the plain examples and the property examples build it from rows in memory. Only the last group uses the database.
RSpec.describe Board::Summary do
  def t(text) = Time.iso8601(text)

  let(:launch) { Date.new(2026, 11, 30) }
  let(:now) { t("2026-12-03T10:00:00Z") }

  def summary(incidents: [], now: self.now, launch_date: launch, **rest)
    build_summary(now: now, launch_date: launch_date, incidents: incidents, **rest)
  end

  def kit_closed(id, closed) = board_incident(id: id, cause: "kit", opened_at: closed - 20.minutes, closed_at: closed)
  def ours_closed(id, closed, cause: "ours") = board_incident(id: id, cause: cause, opened_at: closed - 20.minutes, closed_at: closed)
  def open_one(id, cause) = board_incident(id: id, cause: cause, opened_at: t("2026-12-03T08:00:00Z"))

  # A row-by-row reading of section 2.3 that shares no code with Board::Summary.
  def oracle(incidents, launch, at)
    %w[kit ours].to_h do |sign|
      mine = ->(cause) { sign == "kit" ? cause == "kit" : %w[ours infra].include?(cause) }
      closed_mine = incidents.select { |i| i.closed_at && mine.(i.cause) }
      reset = closed_mine.map(&:closed_at).max || Time.utc(launch.year, launch.month, launch.day)
      unclassified_open = incidents.any? { |i| i.closed_at.nil? && i.cause.nil? }
      classified_open = incidents.any? { |i| i.closed_at.nil? && mine.(i.cause) }
      days = [ (at.utc.to_date - reset.utc.to_date).to_i, 0 ].max
      [ sign, [ days, unclassified_open || classified_open ? "investigating" : "ok", reset ] ]
    end
  end

  describe "C-1: no incident was ever classified to the sign" do
    it "counts both signs from the launch date at 00:00:00 UTC, and both are ok" do
      signs = summary.signs

      expect(signs.fetch(:kit)).to have_attributes(reset_at: t("2026-11-30T00:00:00Z"), days: 3, state: "ok")
      expect(signs.fetch(:ours)).to have_attributes(reset_at: t("2026-11-30T00:00:00Z"), days: 3, state: "ok")
    end
  end

  describe "C-2: closed incidents classified to the sign" do
    it "resets the Kit sign at the latest closed_at of the kit incidents, not the latest opened_at" do
      # Incident 2 opened last but closed first: the sign follows closed_at.
      early_close = board_incident(id: 2, cause: "kit", opened_at: t("2026-12-02T09:00:00Z"), closed_at: t("2026-12-02T09:10:00Z"))
      late_close = board_incident(id: 1, cause: "kit", opened_at: t("2026-12-01T01:00:00Z"), closed_at: t("2026-12-02T20:00:00Z"))
      old = kit_closed(3, t("2026-12-01T05:00:00Z"))

      signs = summary(incidents: [ early_close, late_close, old ]).signs

      expect(signs.fetch(:kit)).to have_attributes(reset_at: t("2026-12-02T20:00:00Z"), days: 1)
      expect(signs.fetch(:ours)).to have_attributes(reset_at: t("2026-11-30T00:00:00Z"), days: 3)
    end

    it "lets closed ours and closed infra both feed the ours sign, the latest of either winning, and leaves Kit alone" do
      signs = summary(incidents: [ ours_closed(1, t("2026-12-01T10:00:00Z")), ours_closed(2, t("2026-12-02T10:00:00Z"), cause: "infra") ]).signs
      expect(signs.fetch(:ours)).to have_attributes(reset_at: t("2026-12-02T10:00:00Z"), days: 1)
      expect(signs.fetch(:kit)).to have_attributes(reset_at: t("2026-11-30T00:00:00Z"))

      later_ours = summary(incidents: [ ours_closed(1, t("2026-12-02T10:00:00Z")), ours_closed(2, t("2026-12-01T10:00:00Z"), cause: "infra") ]).signs
      expect(later_ours.fetch(:ours).reset_at).to eq(t("2026-12-02T10:00:00Z"))
    end

    it "uses a closed_at before the launch date as it is (the seed case: the Kit sign shows 1 day on launch day)" do
      seed = kit_closed(1, t("2026-11-29T14:15:00Z"))

      signs = summary(incidents: [ seed ], now: t("2026-11-30T12:00:00Z")).signs

      expect(signs.fetch(:kit)).to have_attributes(reset_at: t("2026-11-29T14:15:00Z"), days: 1)
    end
  end

  describe "C-3: an open incident with no cause" do
    it "puts both signs on investigating without moving reset_at or days" do
      incidents = [ kit_closed(1, t("2026-12-01T10:00:00Z")), ours_closed(2, t("2026-12-02T10:00:00Z")) ]
      before = summary(incidents: incidents).signs

      after = summary(incidents: incidents + [ open_one(3, nil) ]).signs

      %i[kit ours].each do |sign|
        expect(after.fetch(sign).state).to eq("investigating")
        expect(after.fetch(sign).reset_at).to eq(before.fetch(sign).reset_at)
        expect(after.fetch(sign).days).to eq(before.fetch(sign).days)
      end
    end
  end

  describe "C-4: an open incident classified to a sign" do
    it "puts only the Kit sign on investigating for an open kit incident" do
      signs = summary(incidents: [ open_one(1, "kit") ]).signs

      expect(signs.fetch(:kit).state).to eq("investigating")
      expect(signs.fetch(:ours).state).to eq("ok")
    end

    it "puts only the ours sign on investigating for an open infra incident, and for an open ours one" do
      %w[infra ours].each do |cause|
        signs = summary(incidents: [ open_one(1, cause) ]).signs

        expect(signs.fetch(:ours).state).to eq("investigating"), cause
        expect(signs.fetch(:kit).state).to eq("ok"), cause
      end
    end
  end

  describe "C-3 and C-4 together, and an open incident that closes" do
    it "keeps both signs investigating when an unclassified one and a classified one are open" do
      signs = summary(incidents: [ open_one(1, nil), open_one(2, "kit") ]).signs

      expect(signs.values.map(&:state)).to eq(%w[investigating investigating])
    end

    it "resets the Kit sign at its closed_at once an open kit incident closes" do
      open_kit = open_one(1, "kit")
      expect(summary(incidents: [ open_kit ]).signs.fetch(:kit)).to have_attributes(state: "investigating", reset_at: t("2026-11-30T00:00:00Z"))

      closed = board_incident(id: 1, cause: "kit", opened_at: open_kit.opened_at, closed_at: t("2026-12-03T09:00:00Z"))
      expect(summary(incidents: [ closed ]).signs.fetch(:kit)).to have_attributes(state: "ok", reset_at: t("2026-12-03T09:00:00Z"), days: 0)
    end
  end

  describe "C-5: a closed incident with cause pending" do
    it "changes nothing until the owner classifies it, then moves the ours sign to its closed_at (AC-051)" do
      pending_row = board_incident(id: 9, cause: "pending", opened_at: t("2026-12-03T01:00:00Z"), closed_at: t("2026-12-03T02:00:00Z"))
      base = summary(incidents: [ kit_closed(1, t("2026-12-01T10:00:00Z")) ]).signs

      with_pending = summary(incidents: [ kit_closed(1, t("2026-12-01T10:00:00Z")), pending_row ]).signs
      expect(with_pending).to eq(base)

      classified = pending_row.dup.tap { |row| row.cause = "ours" }
      moved = summary(incidents: [ kit_closed(1, t("2026-12-01T10:00:00Z")), classified ]).signs
      expect(moved.fetch(:ours)).to have_attributes(reset_at: t("2026-12-03T02:00:00Z"), days: 0)
      expect(moved.fetch(:kit)).to eq(base.fetch(:kit))
    end
  end

  describe "QA-08 cases" do
    it "(a) no incidents: both signs count the days since the launch date" do
      expect(summary.signs.values.map { |s| [ s.days, s.state ] }).to eq([ [ 3, "ok" ], [ 3, "ok" ] ])
    end

    it "(b) one open unclassified incident: both investigating, neither resets" do
      signs = summary(incidents: [ open_one(1, nil) ]).signs

      expect(signs.values.map { |s| [ s.days, s.state, s.reset_at ] }).to eq([ [ 3, "investigating", t("2026-11-30T00:00:00Z") ] ] * 2)
    end

    it "(c) one closed kit incident: the Kit sign resets to days since its closed_at, ours does not" do
      signs = summary(incidents: [ kit_closed(1, t("2026-12-02T23:00:00Z")) ]).signs

      expect(signs.fetch(:kit)).to have_attributes(days: 1, state: "ok", reset_at: t("2026-12-02T23:00:00Z"))
      expect(signs.fetch(:ours)).to have_attributes(days: 3)
    end

    it "(d) one closed pending incident: neither resets, and the row is listed with cause pending" do
      row = board_incident(id: 1, cause: "pending", opened_at: t("2026-12-02T01:00:00Z"), closed_at: t("2026-12-02T02:00:00Z"))
      result = summary(incidents: [ row ])

      expect(result.signs.values.map(&:days)).to eq([ 3, 3 ])
      expect(result.incidents.map { |i| [ i.fetch("state"), i.fetch("cause") ] }).to eq([ %w[closed pending] ])
    end
  end

  describe "the CON-days-since-003 section 5 sample, board on launch day" do
    it "gives the signs and the month of the sample exactly" do
      seed = board_incident(id: 1, cause: "kit", opened_at: t("2026-11-29T14:00:00Z"), closed_at: t("2026-11-29T14:15:00Z"), human_minutes: 15, found_while_building: true)
      # Spec-local, not a seed: it closes no later than the seed, so the Kit sign keeps the seed's closed_at.
      second = board_incident(id: 2, cause: "kit", opened_at: t("2026-11-29T13:50:00Z"), closed_at: t("2026-11-29T14:05:00Z"), human_minutes: 15, found_while_building: true)

      body = summary(incidents: [ second, seed ], now: t("2026-11-30T12:00:00Z")).to_h

      expect(body.fetch("signs")).to eq(
        "kit" => { "days" => 1, "state" => "ok", "reset_at" => "2026-11-29T14:15:00Z" },
        "ours" => { "days" => 0, "state" => "ok", "reset_at" => "2026-11-30T00:00:00Z" }
      )
      expect(body.fetch("month")).to eq("label" => "2026-11", "incidents" => 2, "median_ttf_minutes" => 15, "human_minutes" => 30)
      expect(body.fetch("generated_at")).to eq("2026-11-30T12:00:00Z")
      expect(body.fetch("launch_date")).to eq("2026-11-30")
      expect(body.fetch("checks").map { |c| c.fetch("status") }).to eq([ "never_run" ] * 6)
      expect(board_json_problems(body)).to eq([])
    end
  end

  describe "days at the edges" do
    it "gives 0 and ok when the launch date is after today, never a negative number" do
      signs = summary(launch_date: Date.new(2026, 12, 25)).signs

      expect(signs.values.map { |s| [ s.days, s.state ] }).to eq([ [ 0, "ok" ], [ 0, "ok" ] ])
      expect(summary(launch_date: Date.new(2026, 12, 25)).to_h.dig("signs", "kit", "days")).to eq(0)
    end

    it "turns 0 into 1 exactly at the next UTC midnight" do
      reset = kit_closed(1, t("2026-12-01T23:59:59Z"))

      expect(summary(incidents: [ reset ], now: t("2026-12-01T23:59:59.999Z")).signs.fetch(:kit).days).to eq(0)
      expect(summary(incidents: [ reset ], now: t("2026-12-02T00:00:00Z")).signs.fetch(:kit).days).to eq(1)
    end

    it "gives the same answer under +05:45 and under New York across a DST change" do
      zones = [ "Asia/Kathmandu", "America/New_York" ]
      # New York leaves daylight time on 2026-11-01: a reset before it and a now after it.
      reset = kit_closed(1, t("2026-10-31T23:30:00Z"))
      instants = [ t("2026-11-01T00:00:00Z"), t("2026-11-01T05:30:00Z"), t("2026-11-02T04:59:59Z"), t("2026-11-02T05:00:00Z") ]

      instants.each do |instant|
        expected = summary(incidents: [ reset ], now: instant, launch_date: Date.new(2026, 10, 1)).signs.fetch(:kit).days
        zones.each do |zone|
          Time.use_zone(zone) do
            zoned = summary(incidents: [ reset ], now: instant.in_time_zone, launch_date: Date.new(2026, 10, 1)).signs.fetch(:kit).days
            expect(zoned).to eq(expected), "#{zone} at #{instant.iso8601}"
          end
        end
      end
    end
  end

  describe "an unknown cause (CON-days-since-003 section 7)" do
    it "raises instead of drawing a sign that might be wrong" do
      bogus = board_incident(id: 1, cause: "bogus", opened_at: t("2026-12-01T00:00:00Z"), closed_at: t("2026-12-01T01:00:00Z"))

      expect { summary(incidents: [ bogus ]) }.to raise_error(Board::Summary::UnknownCause, /bogus/)
    end
  end

  describe "the check rows" do
    it "lists one row per manifest check in manifest order, with the priority from the manifest" do
      rows = summary.checks

      expect(rows.map(&:id)).to eq(%w[contract_drift webhook_round_trip signature_replay token_health milestone_correctness rate_budget])
      expect(rows.map(&:priority)).to eq(%w[must must must must must should])
    end

    it "shows the run it is given: status, time and duration" do
      run = BoardHelpers::RunRow.new(check_id: "rate_budget", status: "pass", ran_at: t("2026-12-03T03:00:00Z"), duration_ms: 12)

      row = summary(latest_runs: { "rate_budget" => run }).checks.last

      expect(row).to have_attributes(id: "rate_budget", status: "pass", ran_at: run.ran_at, duration_ms: 12)
    end

    it "shows a check that never ran as never_run with no time and no duration" do
      row = summary.checks.first

      expect(row).to have_attributes(status: "never_run", ran_at: nil, duration_ms: nil)
    end

    it "drops a check that is not in the manifest, and ignores runs for ids the manifest does not list" do
      five = board_checks.reject { |c| c.id == "rate_budget" }
      removed_run = BoardHelpers::RunRow.new(check_id: "rate_budget", status: "pass", ran_at: now, duration_ms: 1)

      result = summary(checks: five, latest_runs: { "rate_budget" => removed_run })

      expect(result.checks.map(&:id)).to eq(five.map(&:id))
      expect(result.to_h.fetch("checks").map { |c| c.fetch("id") }).not_to include("rate_budget")
    end
  end

  describe "this month" do
    def month_of(incidents, at: now) = summary(incidents: incidents, now: at).month

    it "labels the UTC month of now and counts by opened_at, excluding the last second of October and including the first of November" do
      before = board_incident(id: 1, cause: "kit", opened_at: t("2026-10-31T23:59:59Z"), closed_at: t("2026-11-01T00:10:00Z"))
      inside = board_incident(id: 2, cause: "kit", opened_at: t("2026-11-01T00:00:00Z"), closed_at: t("2026-11-01T00:10:00Z"))

      month = month_of([ before, inside ], at: t("2026-11-15T00:00:00Z"))

      expect(month.to_h).to include("label" => "2026-11", "incidents" => 1)
    end

    it "counts open, pending and found-while-building incidents too" do
      rows = [
        open_one(1, nil),
        board_incident(id: 2, cause: "pending", opened_at: t("2026-12-01T01:00:00Z"), closed_at: t("2026-12-01T02:00:00Z")),
        board_incident(id: 3, cause: "kit", opened_at: t("2026-12-01T03:00:00Z"), closed_at: t("2026-12-01T04:00:00Z"), found_while_building: true)
      ]

      expect(month_of(rows).fetch("incidents")).to eq(3)
    end

    it "gives the median of the closed ones: one, two (mean rounded down), three, and none" do
      closed = ->(id, minutes) { board_incident(id: id, cause: "kit", opened_at: t("2026-12-01T00:00:00Z") + id.hours, closed_at: t("2026-12-01T00:00:00Z") + id.hours + minutes.minutes) }

      expect(month_of([ closed.(1, 15) ]).fetch("median_ttf_minutes")).to eq(15)
      expect(month_of([ closed.(1, 15), closed.(2, 20) ]).fetch("median_ttf_minutes")).to eq(17)
      expect(month_of([ closed.(1, 50), closed.(2, 10), closed.(3, 30) ]).fetch("median_ttf_minutes")).to eq(30)
      expect(month_of([ open_one(1, nil) ]).fetch("median_ttf_minutes")).to be_nil
      expect(month_of([]).fetch("median_ttf_minutes")).to be_nil
    end

    it "sums human minutes and counts a missing value as 0" do
      rows = [ 12, nil, 30 ].each_with_index.map do |minutes, index|
        board_incident(id: index + 1, cause: "kit", opened_at: t("2026-12-01T00:00:00Z") + index.hours, closed_at: t("2026-12-01T00:30:00Z") + index.hours, human_minutes: minutes)
      end

      expect(month_of(rows).fetch("human_minutes")).to eq(42)
    end

    it "starts a new month at 2026-12-01T00:00:00Z with label 2026-12 and nothing counted" do
      november = board_incident(id: 1, cause: "kit", opened_at: t("2026-11-29T14:00:00Z"), closed_at: t("2026-11-29T14:15:00Z"), human_minutes: 15)

      month = month_of([ november ], at: t("2026-12-01T00:00:00Z"))

      expect(month.to_h).to eq("label" => "2026-12", "incidents" => 0, "median_ttf_minutes" => nil, "human_minutes" => 0)
    end
  end

  describe "the timeline" do
    it "builds the entries once: asking twice returns the same objects" do
      built = summary(incidents: [ board_incident(id: 1, cause: nil, opened_at: t("2026-12-01T00:00:00Z")) ])

      expect(built.timeline).to equal(built.timeline)
    end

    it "lists the newest opened_at first, a tie going to the higher id, with exactly the INCIDENT keys" do
      same = t("2026-12-02T00:00:00Z")
      rows = [
        board_incident(id: 1, cause: nil, opened_at: t("2026-12-01T00:00:00Z")),
        board_incident(id: 2, cause: nil, opened_at: same),
        board_incident(id: 3, cause: nil, opened_at: same),
        board_incident(id: 4, cause: nil, opened_at: t("2026-12-03T00:00:00Z"))
      ]

      listed = summary(incidents: rows).incidents

      expect(listed.map { |i| i.fetch("id") }).to eq([ 4, 3, 2, 1 ])
      expect(listed.first.keys).to eq(%w[id check_id title state cause opened_at closed_at ttf_minutes human_minutes found_while_building note github_issue_url])
    end

    it "keeps the evidence for the page but never puts it in the JSON rows" do
      row = board_incident(id: 1, cause: nil, opened_at: t("2026-12-01T00:00:00Z"), evidence: { "status" => 503 })
      result = summary(incidents: [ row ])

      expect(result.timeline.first.evidence).to eq("status" => 503)
      expect(result.incidents.first.keys).not_to include("evidence", "last_failed_at", "classified_at")
    end
  end

  describe "the connection" do
    it "maps nil, a lost connection and an active one" do
      expect(summary(connection: nil).connection).to eq(:not_connected)
      expect(summary(connection: { status: "lost" }).connection).to eq(:lost)
      expect(summary(connection: { status: "active" }).connection).to eq(:connected)
    end

    it "keeps only the status: nothing else of the connection reaches the JSON or the object" do
      state = { status: "active", expires_at: t("2026-12-04T00:00:00Z"), baseline_total: 150, refresh_reuse_accepted: true }

      result = summary(connection: state)

      expect(result.to_h.to_json).not_to match(/expires_at|baseline_total|refresh_reuse|"150"|150/)
      expect(result.instance_variables.map { |name| result.instance_variable_get(name) }.inspect).not_to include("baseline_total")
    end
  end

  describe "property: the counter table over random incident sets", :property do
    def random_incidents(rng, id_from: 1)
      Array.new(rng.rand(0..8)) do |index|
        cause = [ nil, "kit", "ours", "infra", "pending" ].sample(random: rng)
        opened = Time.utc(2026, 1, 1) + rng.rand(0..(2 * 365 * 86_400))
        closed = opened + rng.rand(60..(3 * 86_400)) if cause == "pending" || (cause && rng.rand < 0.6)
        board_incident(id: id_from + index, cause: cause, opened_at: opened, closed_at: closed)
      end
    end

    it "agrees with the oracle for both signs over 500 cases, and keeps the extra rules" do
      rng = Random.new(1)

      500.times do |case_number|
        incidents = random_incidents(rng)
        launch = Date.new(2026, 1, 1) + rng.rand(0..400)
        at = Time.utc(2026, 1, 1) + rng.rand(0..(2 * 365 * 86_400))
        expected = oracle(incidents, launch, at)
        signs = build_summary(now: at, launch_date: launch, incidents: incidents).signs
        actual = signs.to_h { |name, sign| [ name.to_s, [ sign.days, sign.state, sign.reset_at ] ] }

        failure = "case #{case_number}"
        expect(actual).to eq(expected), failure
        closed_times = incidents.filter_map(&:closed_at)
        launch_start = Time.utc(launch.year, launch.month, launch.day)
        expect(signs.values.map(&:days).min).to be >= 0, failure
        expect(signs.values.map(&:reset_at)).to all(satisfy { |reset| reset == launch_start || closed_times.include?(reset) }), failure

        # C-5: a closed pending row changes nothing.
        pending_row = board_incident(id: 99, cause: "pending", opened_at: at - 1.day, closed_at: at - 1.hour)
        with_pending = build_summary(now: at, launch_date: launch, incidents: incidents + [ pending_row ]).signs
        expect(with_pending).to eq(signs), "#{failure}: pending"

        # An open incident moves states only, never reset_at or days.
        open_row = board_incident(id: 98, cause: [ nil, "kit", "ours", "infra" ].sample(random: rng), opened_at: at - 1.hour)
        with_open = build_summary(now: at, launch_date: launch, incidents: incidents + [ open_row ]).signs
        expect(with_open.transform_values { |s| [ s.days, s.reset_at ] }).to eq(signs.transform_values { |s| [ s.days, s.reset_at ] }), "#{failure}: open"
      end
    end
  end

  describe "property: the days arithmetic", :property do
    def zones = [ "UTC", "Asia/Kathmandu", "America/New_York", "Australia/Lord_Howe", "Pacific/Kiritimati" ]

    def days_of(reset, at, zone: nil)
      row = board_incident(id: 1, cause: "kit", opened_at: reset - 1.hour, closed_at: reset)
      reset_in = zone ? reset.in_time_zone(zone) : reset
      row.closed_at = reset_in
      at_in = zone ? at.in_time_zone(zone) : at
      build_summary(now: at_in, launch_date: Date.new(2026, 1, 1), incidents: [ row ]).signs.fetch(:kit).days
    end

    it "equals the UTC date difference, never goes down, adds exactly 1 at each UTC midnight, and ignores the zone (1000 cases)" do
      rng = Random.new(1)

      1000.times do |case_number|
        reset = Time.utc(2026, 1, 1) + rng.rand(0..(300 * 86_400))
        at = if rng.rand < 0.25
          midnight = Time.utc(2026, 1, 1) + rng.rand(0..400) * 86_400
          midnight + rng.rand(-2.0..2.0)
        else
          Time.utc(2026, 1, 1) + rng.rand(0..(400 * 86_400))
        end
        failure = "case #{case_number}: reset #{reset.iso8601(3)} now #{at.iso8601(3)}"

        days = days_of(reset, at)
        expected = at >= reset ? (at.utc.to_date - reset.utc.to_date).to_i : 0
        expect(days).to eq(expected), failure

        expect(days_of(reset, at + rng.rand(0..(3 * 86_400)))).to be >= days, failure

        next_midnight = Time.utc(at.utc.year, at.utc.month, at.utc.day) + 86_400
        before = days_of(reset, next_midnight - 0.001)
        after = days_of(reset, next_midnight)
        expect(after - before).to eq(next_midnight.to_date > reset.utc.to_date ? 1 : 0), failure

        zone = zones.sample(random: rng)
        expect(days_of(reset, at, zone: zone)).to eq(days), "#{failure} in #{zone}"
      end
    end
  end

  describe "property: the JSON body", :property do
    it "passes BOARD_JSON and INCIDENT, is sorted, uses one time format, and counts the month right (200 cases)" do
      rng = Random.new(1)
      runs = %w[pass fail error]

      200.times do |case_number|
        incidents = Array.new(rng.rand(0..8)) do |index|
          cause = [ nil, "kit", "ours", "infra", "pending" ].sample(random: rng)
          opened = Time.utc(2026, 10, 1) + rng.rand(0..(120 * 86_400)) + rng.rand
          closed = opened + rng.rand(60..86_400) + rng.rand if cause == "pending" || (cause && rng.rand < 0.6)
          board_incident(id: index + 1, cause: cause, opened_at: opened, closed_at: closed, human_minutes: [ nil, rng.rand(0..90) ].sample(random: rng))
        end
        at = Time.utc(2026, 10, 1) + rng.rand(0..(150 * 86_400)) + rng.rand
        latest = board_checks.select { rng.rand < 0.5 }.to_h do |check|
          [ check.id, BoardHelpers::RunRow.new(check_id: check.id, status: runs.sample(random: rng), ran_at: at - rng.rand(1..86_400) - rng.rand, duration_ms: rng.rand(0..5000)) ]
        end
        body = build_summary(now: at, incidents: incidents, latest_runs: latest).to_h
        failure = "case #{case_number}"

        expect(board_json_problems(body)).to eq([]), failure
        expect(body.fetch("incidents").flat_map { |item| incident_problems(item) }).to eq([]), failure
        opened_list = body.fetch("incidents").map { |item| [ item.fetch("opened_at"), item.fetch("id") ] }
        expect(opened_list).to eq(opened_list.sort.reverse), failure

        times = [ body["generated_at"], *body["signs"].values.map { |s| s["reset_at"] }, *body["checks"].filter_map { |c| c["ran_at"] },
                  *body["incidents"].flat_map { |i| i.values_at("opened_at", "closed_at").compact } ]
        expect(times).to all(match(BoardHelpers::TIME_FORMAT)), failure

        month_start = Time.utc(at.year, at.month, 1)
        month_end = month_start.next_month
        expect(body.dig("month", "incidents")).to eq(incidents.count { |i| i.opened_at >= month_start && i.opened_at < month_end }), failure
      end
    end
  end

  describe "the database loader" do
    let(:ran) { Time.utc(2026, 11, 30, 3, 0, 0) }

    it "reads the manifest checks and the latest CheckRun of each by ran_at, not by id" do
      CheckRun.create!(check_id: "rate_budget", status: "pass", ran_at: ran, duration_ms: 12)
      CheckRun.create!(check_id: "rate_budget", status: "fail", ran_at: ran - 2.hours, duration_ms: 99) # saved later, ran earlier
      CheckRun.create!(check_id: "not_in_manifest", status: "pass", ran_at: ran, duration_ms: 1)

      rows = described_class.build(now: ran + 1.hour).checks

      expect(rows.map(&:id)).to eq(Canary::Manifest.checks.map(&:id))
      expect(rows.find { |row| row.id == "rate_budget" }).to have_attributes(status: "pass", ran_at: ran, duration_ms: 12)
      expect(rows.count { |row| row.status == "never_run" }).to eq(5)
    end

    it "takes the launch date and the check priorities from the manifest" do
      result = described_class.build(now: ran)

      expect(result.to_h.fetch("launch_date")).to eq(Canary::Manifest.launch_date.iso8601)
      expect(result.checks.map(&:priority)).to eq(Canary::Manifest.checks.map(&:priority))
    end

    it "drops the removed check from the rows and ignores its runs when the manifest lists five (AC-040 clause)" do
      five = Canary::Manifest.current.checks.reject { |check| check.id == "rate_budget" }
      allow(Canary::Manifest.current).to receive(:checks).and_return(five)
      CheckRun.create!(check_id: "rate_budget", status: "pass", ran_at: ran, duration_ms: 1)

      expect(described_class.build(now: ran).checks.map(&:id)).to eq(five.map(&:id))
    end

    it "asks the Kit connection seam, and keeps only its status" do
      allow(Canary::KitAccess).to receive(:connection_state).and_return({ status: "lost", baseline_total: 150 })

      expect(described_class.build(now: ran).connection).to eq(:lost)
    end

    it "gives the same signs as the oracle over 20 histories played through the recorder and the owner's classify (at most a few seconds)" do
      rng = Random.new(1)

      20.times do |case_number|
        Incident.delete_all
        CheckRun.delete_all
        clock = Time.utc(2026, 11, 30)
        IncidentHistories.generate(rng, max_steps: 12).each do |step|
          clock += step[:minutes].minutes
          travel_to(clock)
          if step[:op] == :classify
            open_or_closed = Incident.order(:id).to_a
            target = open_or_closed[(step[:pick] * open_or_closed.size).floor]
            target&.update!(cause: step[:cause], classified_at: clock)
          else
            Canary::IncidentRecorder.record(CheckRun.create!(check_id: step[:check_id], status: step[:op].to_s, ran_at: clock, duration_ms: 1))
          end
        end
        travel_to(clock + 1.day)

        stored = Incident.all.to_a
        launch = Canary::Manifest.launch_date
        expected = oracle(stored, launch, Time.now.utc)
        built = described_class.build.signs.to_h { |name, sign| [ name.to_s, [ sign.days, sign.state, sign.reset_at ] ] }

        expect(built).to eq(expected), "case #{case_number}"
      end
    end
  end
end
