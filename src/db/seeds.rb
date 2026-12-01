# Records the app needs in every environment. Idempotent: script/init.sh runs it on every start, and the key of
# each entry is (check_id, title, found_while_building), so a second run finds the row and leaves it as the owner
# last left it (CON-days-since-003 I-09).
#
# The incidents are the Kit surprises found while building (DIS-001). They are closed, cause kit, so on launch the
# Kit sign counts from their closed_at (CON-003 section 2.4). This file is one of the three writers of Incident
# (spec/architecture/boundaries_spec.rb).
#
# The first entry has the frozen text (CON-003 section 5). The second one, the token lifetime that contradicts the
# docs, was approved by the owner (decision D-4). It opens at the capture time of fixtures/external/kit/oauth_token.json,
# the first response that showed 172799 seconds, and closes with the first entry so the Kit sign still counts from
# 2026-11-29T14:15:00Z. Its note only repeats DIS-001 and the fixtures.
dis_001_entries = [
  {
    check_id: "token_health", title: "Kit accepted the same refresh token twice",
    opened_at: Time.utc(2026, 11, 29, 14, 0, 0), closed_at: Time.utc(2026, 11, 29, 14, 15, 0), human_minutes: 15,
    note: "Kit's docs say refresh tokens are single-use; a reused one returned 200."
  },
  {
    check_id: "token_health", title: "Kit's token lifetime is not what its docs say",
    opened_at: Time.utc(2026, 11, 29, 14, 6, 31), closed_at: Time.utc(2026, 11, 29, 14, 15, 0), human_minutes: 10,
    note: "Kit's docs show 7200 and 172800 seconds for a token's life; the first token response said 172799."
  }
]

dis_001_entries.each do |entry|
  Incident.find_or_create_by!(check_id: entry[:check_id], title: entry[:title], found_while_building: true) do |incident|
    incident.opened_at = entry[:opened_at]
    incident.closed_at = entry[:closed_at]
    incident.last_failed_at = entry[:opened_at]
    incident.classified_at = entry[:closed_at]
    incident.cause = "kit"
    incident.human_minutes = entry[:human_minutes]
    incident.note = entry[:note]
  end
end
