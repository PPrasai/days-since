require "nokogiri"

# Helpers for the board request specs (Slice 5): incidents and check runs made straight in the database, and the
# page read back as a document. Never used for a check run through Kit: the rows are built, not fetched.
module BoardRequests
  NOW = Time.utc(2026, 12, 3, 10, 0, 0)

  def make_open_incident(check_id: "contract_drift", cause: nil, opened_at: NOW - 2.hours, **rest)
    Incident.create!(check_id: check_id, title: "#{check_id} drifted", note: "#{check_id} failed.", cause: cause,
                     opened_at: opened_at, last_failed_at: opened_at, **rest)
  end

  def make_closed_incident(check_id: "webhook_round_trip", cause: "kit", opened_at: NOW - 5.hours, closed_at: NOW - 4.hours, **rest)
    Incident.create!({ check_id: check_id, title: "#{check_id} was down", note: "#{check_id} failed.", cause: cause,
                       opened_at: opened_at, closed_at: closed_at, last_failed_at: opened_at }.merge(rest))
  end

  def make_run(check_id, status: "pass", ran_at: NOW - 1.hour, duration_ms: 45)
    CheckRun.create!(check_id: check_id, status: status, ran_at: ran_at, duration_ms: duration_ms)
  end

  def load_seeds = load(Rails.root.join("db/seeds.rb"))

  def board_page = Nokogiri::HTML(response.body)
  def board_json = JSON.parse(response.body)
end

RSpec.configure { |config| config.include BoardRequests, type: :request }
