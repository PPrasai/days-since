module BoardHelper
  CAUSE_LABELS = { "kit" => "Kit", "ours" => "us", "infra" => "infrastructure", "pending" => "cause pending" }.freeze
  STATUS_WORDS = { "pass" => "pass", "fail" => "fail", "error" => "error", "never_run" => "not run yet" }.freeze
  MINUTES_PER_DAY = 1440

  # "29 Nov 2026". Always UTC, whatever Time.zone is.
  def board_date(time) = time.getutc.strftime("%-d %b %Y")

  # "29 Nov 2026, 14:15 UTC".
  def board_datetime(time) = time.getutc.strftime("%-d %b %Y, %H:%M UTC")

  # The machine value of a <time> tag: whole seconds and a Z, as in the JSON.
  def board_iso(time) = time.getutc.iso8601

  # "0 days", "1 day", "3 days".
  def day_count(count) = "#{count} #{count == 1 ? 'day' : 'days'}"

  # "15 min", "1 h 5 min", "2 days 3 h". Nil means the incident is still open.
  def time_to_fix(minutes) = minutes.nil? ? "still open" : minutes_text(minutes)

  # "45 ms" under one second, "1.2 s" above.
  def check_duration(milliseconds) = milliseconds < 1000 ? "#{milliseconds} ms" : format("%.1f s", milliseconds / 1000.0)

  # The owner's minutes, or a plain note that they are not in yet.
  def human_minutes_text(minutes) = minutes.nil? ? "not recorded yet" : minutes_text(minutes)

  # An open incident with no cause is still being looked at. A cause we do not know is shown as it is.
  def cause_label(cause) = cause.nil? ? "investigating" : CAUSE_LABELS.fetch(cause, cause.to_s)

  def status_word(status) = STATUS_WORDS.fetch(status, status.to_s)

  SIGN_TITLES = { kit: "Days since Kit surprised us", ours: "Days since we surprised ourselves" }.freeze

  # The fixed title of a sign. An unknown name raises, so a typo cannot draw a blank sign.
  def sign_title(name) = SIGN_TITLES.fetch(name)

  # [the value for data-status, the words] of one check row. When the Kit connection is lost, the token_health row says
  # so in place of its last status. Every other row, and every other connection state, shows the stored status.
  def check_status(row, connection)
    return [ "lost", "Kit connection lost" ] if connection == :lost && row.id == "token_health"

    [ row.status, status_word(row.status) ]
  end

  # "2026-11" becomes "November 2026".
  def month_name(label) = Date.strptime(label, "%Y-%m").strftime("%B %Y")

  # The accessible name of a sign: "Days since Kit surprised us: 1 day, ok".
  def sign_name(title, days, state) = "#{title}: #{day_count(days)}, #{state}"

  # Only a link to GitHub is made a link. Anything else, such as a javascript: address, is shown as text.
  def github_issue_link?(url) = url.to_s.start_with?("https://github.com/")

  private

  def minutes_text(minutes)
    days, rest = minutes.divmod(MINUTES_PER_DAY)
    hours, mins = rest.divmod(60)
    parts = if days.positive?
      [ day_count(days), (hours.positive? ? "#{hours} h" : nil) ]
    elsif hours.positive?
      [ "#{hours} h", (mins.positive? ? "#{mins} min" : nil) ]
    else
      [ "#{mins} min" ]
    end
    parts.compact.join(" ")
  end
end
