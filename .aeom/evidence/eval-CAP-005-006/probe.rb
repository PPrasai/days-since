# Evaluator probe (AC-041, AC-045, AC-050) — run with `bin/rails runner /probe/probe.rb` in a throwaway container
# whose /app/storage is a tmpfs (fresh schema-loaded DB). Real Kit::Client over real HTTP to a local stand-in
# server that serves the captured fixtures (read-only /fixtures). No WebMock, no stubs of the code under test.
require "socket"
require "json"

def say(*a) = puts(a.join(" "))
$fails = 0
def expect!(label, cond)
  say(cond ? "  OK  " : "  BAD ", label)
  $fails += 1 unless cond
end

FIX = "/fixtures/external/kit"
def body(name) = JSON.parse(File.read("#{FIX}/#{name}.json")).fetch("body")

# ---------------------------------------------------------------- local stand-in for api.kit.com
$drift = false
$hits = 0
server = TCPServer.new("127.0.0.1", 0)
PORT = server.addr[1]
Thread.new do
  loop do
    sock = server.accept
    begin
      req = sock.gets.to_s
      while (line = sock.gets) && line != "\r\n"; end
      $hits += 1
      path = req.split(" ")[1].to_s
      payload =
        case path
        when %r{\A/v4/account}
          b = body("account_get")
          if $drift
            b = JSON.parse(b.to_json)
            b["account"]["plan"]["trial"] = b["account"]["plan"].delete("on_trial")
          end
          b
        when %r{\A/v4/subscribers\?.*include_total_count} then body("subscribers_list.total_count")
        when %r{\A/v4/subscribers} then body("subscribers_list")
        when %r{\A/v4/tags} then body("tags_list")
        when %r{\A/v4/webhook_endpoints} then body("webhook_endpoints_list")
        end
      status, text = payload ? [ 200, payload.to_json ] : [ 404, "{}" ]
      sock.write("HTTP/1.1 #{status} X\r\nContent-Type: application/json\r\nContent-Length: #{text.bytesize}\r\nConnection: close\r\n\r\n#{text}")
    ensure
      sock.close
    end
  end
end

def probe_client
  c = Kit::Client.new(access_token: "tok_EVAL_PROBE_zz9", logger: Logger.new(nil))
  c.connection.url_prefix = "http://127.0.0.1:#{PORT}"
  c
end
Canary::KitAccess.define_singleton_method(:client) { probe_client }

say "rails env:", Rails.env, " cache:", Rails.cache.class.name, " db:", ActiveRecord::Base.connection_db_config.database
say "start: incidents=#{Incident.count} check_runs=#{CheckRun.count}"

# ---------------------------------------------------------------- AC-041
say "\n== AC-041: contract_drift via RunCheckJob, drift x3 then normal (real HTTP to stand-in)"
$drift = true
3.times do |n|
  RunCheckJob.perform_now("contract_drift")
  run = CheckRun.where(check_id: "contract_drift").order(:id).last
  inc = Incident.where(check_id: "contract_drift")
  acct = run.evidence["endpoints"].find { |e| e["id"] == "kit.account.get" }
  say "  run #{n + 1}: status=#{run.status} account=#{acct.slice('result', 'http_status', 'paths')} incidents=#{inc.count} open=#{inc.open_now.count} cause=#{inc.last&.cause.inspect}"
  expect!("run #{n + 1} is fail", run.status == "fail")
  expect!("run #{n + 1}: exactly one incident, open, cause null", inc.count == 1 && inc.open_now.count == 1 && inc.last.cause.nil?)
  expect!("run #{n + 1}: evidence names /account/plan/on_trial", acct["paths"].include?("/account/plan/on_trial"))
  sleep 1.1
end
first_ev = Incident.where(check_id: "contract_drift").sole.evidence
$drift = false
RunCheckJob.perform_now("contract_drift")
run4 = CheckRun.where(check_id: "contract_drift").order(:id).last
inc = Incident.where(check_id: "contract_drift").sole
say "  run 4: status=#{run4.status} incident state=#{inc.state} cause=#{inc.cause} closed_at=#{inc.closed_at&.iso8601} run4.ran_at=#{run4.ran_at.iso8601} ttf=#{inc.ttf_minutes}"
say "  incident note: #{inc.note}"
say "  incident title: #{inc.title}"
expect!("run 4 is pass", run4.status == "pass")
expect!("incident closed as pending at run 4's ran_at", inc.state == "closed" && inc.cause == "pending" && inc.closed_at == run4.ran_at)
expect!("incident evidence unchanged since run 1", inc.evidence == first_ev)
expect!("4 contract_drift CheckRuns", CheckRun.where(check_id: "contract_drift").count == 4)
expect!("no response value (account name/email) in evidence", !inc.evidence.to_json.match?(/@|primary_email|"name"/))

# ---------------------------------------------------------------- AC-045
say "\n== AC-045: rate_budget after real Kit::Client calls (dev cache #{Rails.cache.class.name})"
RunCheckJob.perform_now("rate_budget")
rb = CheckRun.where(check_id: "rate_budget").order(:id).last
say "  after the 20 drift-check calls above: status=#{rb.status} evidence=#{rb.evidence}"
# Wait for a fresh minute so the next burst lands in one minute.
sleep(61 - Time.now.sec) if Time.now.sec > 45
c = probe_client
before = Kit::RateCounter.counts_for_last_hour.values.max.to_i
7.times { c.tags }
RunCheckJob.perform_now("rate_budget")
rb = CheckRun.where(check_id: "rate_budget").order(:id).last
say "  +7 calls: status=#{rb.status} evidence=#{rb.evidence} (peak before=#{before})"
expect!("peak reflects the calls just made and passes", rb.status == "pass" && rb.evidence["peak_per_minute"] >= 7)
sleep(61 - Time.now.sec) if Time.now.sec > 30
t0 = Time.now
300.times { c.tags }
minute_same = (Time.now.to_i / 60) == (t0.to_i / 60)
RunCheckJob.perform_now("rate_budget")
rb = CheckRun.where(check_id: "rate_budget").order(:id).last
say "  +300 calls in #{(Time.now - t0).round(1)} s (one minute: #{minute_same}): status=#{rb.status} evidence=#{rb.evidence}"
expect!("300+ calls in one minute -> fail with peak >= 300", rb.status == "fail" && rb.evidence["peak_per_minute"] >= 300)
ri = Incident.where(check_id: "rate_budget").last
say "  rate_budget incident: state=#{ri&.state} note=#{ri&.note}"
expect!("rate_budget fail opened one incident", Incident.where(check_id: "rate_budget").count == 1)
say "  stand-in server hits: #{$hits}"

# ---------------------------------------------------------------- AC-050
say "\n== AC-050: three hand-made histories through Canary::IncidentRecorder"
T = Time.utc(2027, 1, 5, 3, 0, 0)
def rec(check_id, status, minutes, ev = nil)
  run = CheckRun.create!(check_id: check_id, status: status, evidence: ev || { "marker" => "#{check_id}-#{minutes}" }, duration_ms: 1, ran_at: T + minutes.minutes)
  r = Canary::IncidentRecorder.record(run)
  say "    #{check_id} #{status.ljust(5)} t+#{minutes.to_s.rjust(4)}m -> #{r.action}"
  r
end
def rows(id) = Incident.where(check_id: id).order(:opened_at, :id).map { |i| [ i.opened_at - T, i.closed_at && (i.closed_at - T), i.cause, i.last_failed_at - T ] }

say "  H1 signature_replay: fail, error, fail, pass, pass, error, pass"
rec("signature_replay", "fail", 0); rec("signature_replay", "error", 10, { "error_class" => "Timeout::Error" }); rec("signature_replay", "fail", 20)
rec("signature_replay", "pass", 30)
closed1 = Incident.where(check_id: "signature_replay").sole.attributes
rec("signature_replay", "pass", 40); rec("signature_replay", "error", 50, { "error_class" => "X" }); rec("signature_replay", "pass", 65)
r = rows("signature_replay"); say "    rows (s from T): #{r}"
expect!("H1: two incidents (one per pass->fail edge)", r.size == 2)
expect!("H1: first closed pending at t+30, last_failed t+20, ttf 30", r[0] == [ 0.0, 1800.0, "pending", 1200.0 ] && Incident.find(closed1["id"]).ttf_minutes == 30)
expect!("H1: first row byte-identical after later runs (never reopened)", Incident.find(closed1["id"]).attributes == closed1)
expect!("H1: second opened t+50, closed pending t+65", r[1] == [ 3000.0, 3900.0, "pending", 3000.0 ])

say "  H2 webhook_round_trip: error, owner classifies 'kit' while open, fail, pass, pass, fail"
rec("webhook_round_trip", "error", 0, { "error_class" => "Kit::Unavailable" })
Incident.open_now.find_by!(check_id: "webhook_round_trip").update!(cause: "kit", classified_at: T + 5.minutes) # what Admin::IncidentsController#update writes
rec("webhook_round_trip", "fail", 10); rec("webhook_round_trip", "pass", 20); rec("webhook_round_trip", "pass", 30); rec("webhook_round_trip", "fail", 40)
r = rows("webhook_round_trip"); say "    rows: #{r}"
expect!("H2: cause set while open is kept on close", r[0] == [ 0.0, 1200.0, "kit", 600.0 ])
expect!("H2: later failure opens a NEW row with cause null", r.size == 2 && r[1] == [ 2400.0, nil, nil, 2400.0 ])
dup = begin
  Incident.create!(check_id: "webhook_round_trip", title: "x", opened_at: T + 41.minutes, last_failed_at: T + 41.minutes); "inserted"
rescue ActiveRecord::RecordNotUnique => e
  e.class.name
end
expect!("H2: DB refuses a second open row for the same check (partial unique index): #{dup}", dup == "ActiveRecord::RecordNotUnique")

say "  H3 two checks interleaved + an out-of-order pass: contract_drift (fresh) vs milestone_correctness"
Incident.where(check_id: "contract_drift").count.then { |n| say "    (contract_drift already has #{n} closed incident from AC-041)" }
rec("milestone_correctness", "fail", 100); rec("contract_drift", "fail", 101); rec("milestone_correctness", "pass", 99)
rec("contract_drift", "pass", 130); rec("milestone_correctness", "fail", 140); rec("milestone_correctness", "pass", 200)
rm = rows("milestone_correctness"); rc = Incident.where(check_id: "contract_drift").where("opened_at >= ?", T).map { |i| [ i.opened_at - T, i.closed_at - T, i.cause ] }
say "    milestone rows: #{rm}"; say "    contract_drift rows since T: #{rc}"
expect!("H3: older pass (t+99) ignored: milestone incident stays open through it, one row, closed t+200", rm == [ [ 6000.0, 12000.0, "pending", 8400.0 ] ])
expect!("H3: contract_drift closed by its own pass only, at t+130", rc == [ [ 6060.0, 7800.0, "pending" ] ])
expect!("all checks: at most one open incident each", Incident.open_now.group(:check_id).count.values.all? { |v| v <= 1 })

say "\nend: incidents=#{Incident.count} check_runs=#{CheckRun.count}"
say "PROBE RESULT: #{$fails.zero? ? 'ALL OK' : "#{$fails} BAD"}"
say "token string present in any stored evidence/note: #{(CheckRun.pluck(:evidence) + Incident.pluck(:evidence, :note)).to_json.include?('EVAL_PROBE')}"
