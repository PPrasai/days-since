# app/views and app/assets

What the browser receives: HTML templates and the stylesheet.

### src/app/assets/stylesheets/application.css
<!-- sha: 16c00b1cf240 -->

The one stylesheet for the whole site. Propshaft serves it as it is. CSS custom properties (the `--name` values) hold the colours, and a `prefers-color-scheme: dark` block swaps them for dark mode. See [CSS tokens](../02-rails.md#asset-pipeline-propshaft).

```css
/* One small stylesheet for the whole site. Propshaft serves it as it is: no build step. */
:root {
  color-scheme: light dark;
  --ink: #1b1b1f;
  --paper: #fbfaf7;
  --muted: #5d5d66;
  --rule: #d6d3ca;
  --card: #f2f0ea;
  --ok: #17673b;
  --bad: #a4161a;
  --warn: #8a4b00;
  --focus: #0b57d0;
}

@media (prefers-color-scheme: dark) {
  :root {
    --ink: #f1f0ec;
    --paper: #17171a;
    --muted: #a6a6b0;
    --rule: #3a3a42;
    --card: #202024;
    --ok: #6fcf97;
    --bad: #ff8a8a;
    --warn: #ffc266;
    --focus: #8ab4f8;
  }
}
```

The colour tokens. `--ink`, `--paper` and `--muted` are text, background and quiet text. `--rule` and `--card` draw lines and boxes. `--ok`, `--bad` and `--warn` are the status colours, and `--focus` is the keyboard focus ring. `color-scheme: light dark` tells the browser the page supports both. The dark block swaps the values when the reader's system is in dark mode. The values are picked so text has at least 4.5 to 1 contrast on its background.

```css
body {
  margin: 0;
  background: var(--paper);
  color: var(--ink);
  font: 1.125rem/1.6 system-ui, sans-serif;
}
```

The page body: no margin, the two colours, and a system font at 18 px.

```css
/* The page is a column: header (banner), main, footer (contentinfo). The footer sits at the bottom of a short page.
   Plain flow, no JavaScript. Nothing here uses CSS nesting or :has, so an older phone still draws it. Text is 16 px or
   more everywhere. */
.board-page {
  display: flex;
  flex-direction: column;
  min-height: 100vh;
}

.board-header,
.board,
.board-footer {
  box-sizing: border-box;
  width: 100%;
  max-width: 56rem;
  margin: 0 auto;
  padding-right: 1rem;
  padding-left: 1rem;
  overflow-wrap: break-word;
}
```

The page frame. The body is a column of three landmarks: header, main and footer. `.board-page` (set on `<body>` by the board layout) makes it a flex column at least as tall as the screen. The one rule for the three blocks gives each the same centred column: `max-width: 56rem` with `margin: 0 auto`, `width: 100%` so it fills a phone, and `box-sizing: border-box` so the side padding is inside that width. `overflow-wrap: break-word` lets a long word break instead of widening the page.

```css
.board-header {
  padding-top: 1.25rem;
}
```

The header gets space above it.

```css
.board {
  flex: 1 0 auto;
}
```

`flex: 1 0 auto` lets the main part grow to fill the free height, which pushes the footer to the bottom of a short page, and never shrink below its content.

```css
.board-header h1 {
  margin: 0 0 0.25rem;
  font-size: 1.75rem;
  line-height: 1.1;
}
```

The one `h1` of the page, declared once.

```css
.board-footer {
  padding-top: 2rem;
  padding-bottom: 1.5rem;
  color: var(--muted);
  font-size: 1rem;
}

.board-footer p {
  margin: 0;
}
```

The footer: quiet colour, 16 px, and `.board-footer p` takes the default paragraph margin away so the footer height is the padding.

```css
.board h2 {
  margin: 1.5rem 0 0.5rem;
  font-size: 1.25rem;
  line-height: 1.3;
}
```

Section headings inside the main part.

```css
.lede {
  margin: 0 0 0.75rem;
  color: var(--muted);
  font-size: 1rem;
  line-height: 1.4;
}
```

The one line under the title, quiet and 16 px.

```css
.board a {
  color: inherit;
}

.board a:focus-visible,
.board summary:focus-visible {
  outline: 3px solid var(--focus);
  outline-offset: 2px;
}
```

Links keep the text colour. `:focus-visible` draws a 3 px ring on links and on the `summary` of the evidence block, so keyboard users see where they are.

```css
.signs {
  display: grid;
  grid-template-columns: 1fr;
  gap: 0.75rem;
}

.sign {
  min-width: 0;
  padding: 0.5rem 1rem;
  border: 1px solid var(--rule);
  border-radius: 0.5rem;
  background: var(--card);
}

.board .sign h2 {
  margin: 0;
  font-size: 1rem;
  font-weight: 600;
  line-height: 1.3;
}

.sign p {
  margin: 0;
  line-height: 1.3;
}

.sign-count {
  display: flex;
  align-items: baseline;
  gap: 0.5rem;
}

.sign-days {
  font-size: 3rem;
  font-weight: 700;
  line-height: 1.1;
}

.sign-unit {
  font-size: 1.125rem;
}
```

The signs. One column on a phone and two columns from 700 px (see the media query at the end). Each sign is a compact card with a big number.

```css
.sign-state {
  font-weight: 700;
  color: var(--ok);
}

.sign[data-state="investigating"] .sign-state {
  color: var(--warn);
}

.sign-since {
  color: var(--muted);
  font-size: 1rem;
}
```

The state word is green for ok and amber for investigating. The word is always printed, so colour is never the only signal.

```css
.connection {
  margin: 0.75rem 0 0;
  padding: 0.25rem 0.75rem;
  border-left: 4px solid var(--warn);
  font-size: 1rem;
  line-height: 1.4;
}
```

The "Kit not connected" line, marked by an amber bar.

```css
.checks {
  margin: 0;
  padding: 0;
  list-style: none;
}

/* One check row. Narrow screens: the id and the status on the first line, then the priority, the time and the
   duration on a second line that uses the full width. */
.check {
  display: grid;
  grid-template-columns: auto 1fr auto;
  grid-template-areas:
    "id id status"
    "priority time duration";
  column-gap: 0.75rem;
  align-items: baseline;
  padding: 0.25rem 0;
  border-bottom: 1px solid var(--rule);
  font-size: 1rem;
  line-height: 1.4;
}

.check > * {
  min-width: 0;
}

.check-id {
  grid-area: id;
  font-weight: 600;
  overflow-wrap: anywhere;
}

.check-priority {
  grid-area: priority;
}

.check-time {
  grid-area: time;
}

.check-duration {
  grid-area: duration;
}

.check-priority,
.check-time,
.check-duration {
  color: var(--muted);
}

.check-status {
  grid-area: status;
  font-weight: 700;
  text-align: right;
}

.check-status[data-status="pass"] {
  color: var(--ok);
}

.check-status[data-status="fail"] {
  color: var(--bad);
}

.check-status[data-status="error"],
.check-status[data-status="lost"] {
  color: var(--warn);
}

.check-status[data-status="never_run"] {
  color: var(--muted);
}
```

The check list and one check row. On a phone the row is a grid of three columns (`auto 1fr auto`) with two named lines. `grid-template-areas` draws the layout as text: the first line is the id across two columns and the status in the third, and the second line is the priority, the time and the duration. Each child says which area it lives in with `grid-area`, so the order in the HTML does not matter. The status is right-aligned in its own column on line one, and the time and duration share the full-width second line. A row that never ran has only the priority on line two, and a run with no duration leaves the third cell empty. The status colours match the status words: green pass, red fail, amber error, quiet grey for not run yet.

```css
.facts {
  display: grid;
  grid-template-columns: max-content 1fr;
  gap: 0.125rem 0.75rem;
  margin: 0;
}

.facts dt {
  color: var(--muted);
}

.facts dd {
  margin: 0;
  min-width: 0;
}

.month-label {
  margin: 0 0 0.25rem;
  font-weight: 600;
}
```

`.facts` is the term and value list used in the month block and in each incident. `max-content 1fr` puts the terms in a narrow column and gives the rest to the values.

```css
.timeline {
  margin: 0;
  padding: 0;
  list-style: none;
}

.incident {
  min-width: 0;
  padding: 0.75rem 0;
  border-bottom: 1px solid var(--rule);
}

.board .incident h3 {
  margin: 0;
  font-size: 1.125rem;
  line-height: 1.3;
  overflow-wrap: anywhere;
}

.incident p {
  margin: 0.25rem 0;
}

.incident-meta {
  color: var(--muted);
  font-size: 1rem;
}

.incident-note {
  overflow-wrap: anywhere;
}
```

The timeline. Titles and notes use `overflow-wrap: anywhere`, so a very long word cannot push the page wider than the screen.

```css
.incident-evidence pre {
  margin: 0.5rem 0 0;
  padding: 0.5rem;
  border: 1px solid var(--rule);
  border-radius: 0.25rem;
  background: var(--card);
  font-size: 1rem;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}

.how li,
.how p {
  overflow-wrap: anywhere;
}
```

The evidence block. `white-space: pre-wrap` keeps the line breaks of the JSON, and `overflow-wrap: anywhere` breaks long strings. That is what keeps an opened block inside a 390 px screen. The `how` rules do the same for the "How this works" text.

```css
@media (min-width: 700px) {
  .signs {
    grid-template-columns: 1fr 1fr;
  }

  .check {
    grid-template-columns: minmax(12rem, 1.4fr) 4rem 9rem 1.2fr 5rem;
    grid-template-areas: "id priority status time duration";
  }

  .check-status {
    text-align: left;
  }
}
```

From 700 px: signs side by side, and the check row spreads into five columns (`grid-template-areas: "id priority status time duration"`) so all six rows fit in the first screen at 1280 by 800.

### src/app/views/board/show.html.erb
<!-- sha: 9b18b9f0c916 -->

The public board page. ERB is HTML with Ruby inside: `<% ... %>` runs Ruby, `<%= ... %>` prints the result with HTML escaping, so text from an incident can never become markup. Nothing here uses `raw` or `html_safe`. The page has no `<script>`, no `<style>`, no `style=` and no `on...=` attribute. The layout puts this template inside `<body>`, so the `<header>`, `<main>` and `<footer>` below are direct children of `body`: that makes the header the page banner and the footer the contentinfo landmark for screen readers, and `<main>` the main landmark. See [ERB](../02-rails.md#erb-templates) and [the board](../04-our-app.md#the-public-board-slice-5).

```erb
<% content_for :title, "Days Since" %>
<% signs = @summary.signs %>
<% month = @summary.month %>
<% timeline = @summary.timeline %>
```

Setup. `content_for :title` sets the page title for the layout. The locals ask the summary once for the signs, the month block and the timeline. The timeline local matters: the page needs it twice, and a local keeps that to one call.

```erb
<header class="board-header">
  <h1>Days Since</h1>
  <p class="lede">A small Kit app that watches itself, in public. As of <%= board_date(@summary.now) %> (UTC).</p>
</header>
```

The header, outside `<main>`. One `h1` and one short line. It shows the date as of which the days are counted, with no clock time, so the page bytes stay the same all day when nothing changes. That keeps the ETag useful.

```erb
<main class="board">
  <div class="signs">
    <% signs.each do |name, sign| %>
      <section class="sign" data-sign="<%= name %>" data-state="<%= sign.state %>" aria-label="<%= sign_name(sign_title(name), sign.days, sign.state) %>">
        <h2 class="sign-title"><%= sign_title(name) %></h2>
        <p class="sign-count"><span class="sign-days"><%= sign.days %></span> <span class="sign-unit"><%= sign.days == 1 ? "day" : "days" %></span></p>
        <p class="sign-state"><%= sign.state %></p>
        <p class="sign-since">since <time datetime="<%= board_iso(sign.reset_at) %>"><%= board_date(sign.reset_at) %></time></p>
      </section>
    <% end %>
  </div>
```

The two signs. Each is a `section` with an `aria-label` made by `sign_name(sign_title(name), ...)`, such as "Days since Kit surprised us: 1 day, ok". A screen reader reads that, so the number and the state are not lost. The state is text ("ok" or "investigating"), and colour only adds to it. `data-sign` and `data-state` are hooks for CSS and specs. The `time` tag holds the reset instant in `datetime` and the date as text.

```erb
  <% if @summary.connection == :not_connected %>
    <p class="connection" data-connection="not_connected">Kit not connected. Checks that call Kit report error until it is.</p>
  <% end %>
```

The connection line. Shown only when Kit has not been connected. It says that checks which call Kit report error until then.

```erb
  <section class="checks-block">
    <h2>Checks</h2>
    <ul class="checks">
      <% @summary.checks.each do |row| %>
        <li class="check" data-check-id="<%= row.id %>">
          <span class="check-id"><%= row.id %></span>
          <span class="check-priority"><%= row.priority %></span>
          <% status_key, status_text = check_status(row, @summary.connection) %>
          <span class="check-status" data-status="<%= status_key %>"><%= status_text %></span>
          <% if row.ran_at %>
            <time class="check-time" datetime="<%= board_iso(row.ran_at) %>"><%= board_datetime(row.ran_at) %></time>
            <% if row.duration_ms %><span class="check-duration"><%= check_duration(row.duration_ms) %></span><% end %>
          <% end %>
        </li>
      <% end %>
    </ul>
  </section>
```

The checks, as a list and not a wide table, so it fits a phone. One row per manifest check, in manifest order: id, priority and status word. `check_status` gives the `data-status` word and the text together, and says "Kit connection lost" for the `token_health` row when the connection is lost. A row with a run also shows the time (`<time datetime>`). The duration is printed only when the run has one: a missing duration shows nothing, never a made-up "0 ms". A check that never ran shows "not run yet" and no time. The `data-status` attribute drives the colour.

```erb
  <section class="month">
    <h2>This month</h2>
    <p class="month-label"><%= month_name(month.fetch("label")) %></p>
    <dl class="facts">
      <dt>Incidents</dt>
      <dd class="month-incidents"><%= month.fetch("incidents") %></dd>
      <dt>Median time to fix</dt>
      <dd class="month-median"><%= month.fetch("median_ttf_minutes") ? time_to_fix(month.fetch("median_ttf_minutes")) : "no fixes yet" %></dd>
      <dt>Human minutes</dt>
      <dd class="month-human"><%= human_minutes_text(month.fetch("human_minutes")) %></dd>
    </dl>
  </section>
```

This month: the label as a month name, the number of incidents, the median time to fix (or "no fixes yet") and the human minutes. `<dl>` is a list of terms and values.

```erb
  <section class="timeline-block">
    <h2>Timeline</h2>
    <% if timeline.empty? %>
      <p class="timeline-empty">No incidents yet.</p>
    <% else %>
      <ol class="timeline">
        <% timeline.each do |entry| %>
          <li class="incident" data-incident-id="<%= entry.id %>">
            <h3 class="incident-title"><%= entry.title %></h3>
            <p class="incident-meta">
              <time datetime="<%= board_iso(entry.opened_at) %>"><%= board_date(entry.opened_at) %></time>,
              <span class="incident-check"><%= entry.check_id %></span>
              <% if entry.found_while_building %><span class="incident-building">found while building</span><% end %>
            </p>
            <dl class="facts">
              <dt>Cause</dt>
              <dd class="incident-cause"><%= cause_label(entry.cause) %></dd>
              <dt>Time to fix</dt>
              <dd class="incident-fix"><%= time_to_fix(entry.ttf_minutes) %></dd>
              <dt>Human minutes</dt>
              <dd class="incident-human"><%= human_minutes_text(entry.human_minutes) %></dd>
            </dl>
            <p class="incident-note"><%= entry.note %></p>
            <% if entry.github_issue_url.present? %>
              <% if github_issue_link?(entry.github_issue_url) %>
                <p class="incident-issue"><a href="<%= entry.github_issue_url %>" rel="noopener">The GitHub issue</a></p>
              <% else %>
                <p class="incident-issue">Issue: <%= entry.github_issue_url %></p>
              <% end %>
            <% end %>
            <% if entry.evidence.present? %>
              <details class="incident-evidence">
                <summary>Evidence</summary>
                <pre><%= JSON.pretty_generate(entry.evidence) %></pre>
              </details>
            <% end %>
          </li>
        <% end %>
      </ol>
    <% end %>
  </section>
```

The timeline, newest first. With no incident it says "No incidents yet." and is never blank. Each incident shows its title, date, check id, "found while building" when true, cause, time to fix, human minutes and the note. A GitHub link is printed only when the address starts with `https://github.com/`, otherwise the text is shown as it is. The evidence, which was masked when it was saved, goes in a closed `<details>` block inside a `<pre>`, pretty printed. ERB escapes all of it. Only the incident's evidence is shown, never a check run's.

```erb
  <section class="how">
    <h2>How this works</h2>
    <p>Six checks run on a schedule.</p>
    <ul>
      <li>contract_drift asks Kit its read-only questions and compares each answer with the shape we recorded.</li>
      <li>webhook_round_trip adds a canary subscriber and waits up to two minutes for Kit's webhook to arrive.</li>
      <li>signature_replay sends our own webhook address a forged, a stale and a replayed delivery, then a good one.</li>
      <li>token_health asks Kit who we are with the current token and renews the token before it runs out.</li>
      <li>milestone_correctness checks that every subscriber milestone we passed was tagged once.</li>
      <li>rate_budget checks that we stay under half of Kit's call limit.</li>
    </ul>
    <p>A failing check opens one incident. The next pass closes it. The owner then says whose fault it was.</p>
    <p>Kit causes reset the Kit sign, and our code and infrastructure reset ours. An incident nobody has classified yet puts both signs on investigating, without resetting them. One that recovers before it is classified closes as cause pending and resets nothing.</p>
    <p>Counts are whole UTC days, as of the date shown above.</p>
    <p>When one count read from Kit covers several new subscribers, the first processed one is called the milestone reader. Kit does not say which one was the m-th, so this is an approximation.</p>
    <p>Human minutes are entered by the owner. Notes are made from fixed templates. The same data is at <a href="/incidents.json">/incidents.json</a>.</p>
  </section>
```

"How this works" in plain words: the six checks, one incident per failure closed by the next pass, who resets which sign, whole UTC days, the burst approximation of CON-003 section 2.4 (the first processed subscriber is called the milestone reader), who types the human minutes, and the address of the JSON.

```erb
</main>
```

`</main>` closes the main landmark before the footer.

```erb
<footer class="board-footer">
  <p>Days Since is independent, not made by Kit.</p>
</footer>
```

The footer, outside `<main>`, so it is the contentinfo landmark. The words "independent, not made by Kit" are checked by a spec and by the live `site` check.

### src/app/views/layouts/application.html.erb
<!-- sha: b3a3a269462f -->

The frame around every page. Rails made it. We changed the fallback title and the app name from "Src" to "Days Since".

```erb
<!DOCTYPE html>
<html lang="en">
  <head>
    <title><%= content_for(:title) || "Days Since" %></title>
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <meta name="apple-mobile-web-app-capable" content="yes">
    <meta name="application-name" content="Days Since">
    <meta name="mobile-web-app-capable" content="yes">
```

The start of the HTML. `<html lang="en">` says the page is in English, which screen readers and browsers use to pick the right voice and spelling checks. Then the head. The `<title>` uses `content_for(:title)` (set by the page) or falls back to "Days Since". The `viewport` tag makes the page fit a phone screen. The `application-name` meta tag names the app for browsers that can install it.

```erb
    <%= csrf_meta_tags %>
    <%= csp_meta_tag %>

    <%= yield :head %>
```

`csrf_meta_tags` adds a token Rails uses to stop forged form posts. `csp_meta_tag` is for a Content Security Policy, which we have not set yet. `yield :head` lets a page add its own head tags.

```erb
    <%# Enable PWA manifest for installable apps (make sure to enable in config/routes.rb too!) %>
    <%#= tag.link rel: "manifest", href: pwa_manifest_path(format: :json) %>
```

A commented-out line for a web app manifest. `<%#` starts an ERB comment, so nothing is printed.

```erb
    <link rel="icon" href="/icon.png" type="image/png">
    <link rel="icon" href="/icon.svg" type="image/svg+xml">
    <link rel="apple-touch-icon" href="/icon.png">
```

The page icons, served from `public/`.

```erb
    <%# Includes all stylesheet files in app/assets/stylesheets %>
    <%= stylesheet_link_tag :app, "data-turbo-track": "reload" %>
    <%= javascript_importmap_tags %>
  </head>
```

`stylesheet_link_tag :app` links every stylesheet in `app/assets/stylesheets`. `javascript_importmap_tags` writes the importmap and the script that loads `application.js`.

```erb
  <body>
    <%= yield %>
  </body>
</html>
```

The body. `yield` is where the page's own HTML goes, here `board/show.html.erb`.

### src/app/views/layouts/mailer.html.erb
<!-- sha: 3be3ece9c575 -->

The HTML wrapper for emails. Days Since sends no email, so it is unused.

### src/app/views/layouts/mailer.text.erb
<!-- sha: 51353f9de3a2 -->

The plain text wrapper for emails. Unused for the same reason.

### src/app/views/pwa/manifest.json.erb
<!-- sha: cfb436d1895b -->

A template for a web app manifest, which lets a site be installed like an app. Our layout has that line commented out, so this is not served. We may remove it.

### src/app/views/pwa/service-worker.js
<!-- sha: 54bba97f108a -->

A starter service worker for installable web apps. It is not used, because the manifest is switched off.

### src/app/views/admin/incidents/index.html.erb
<!-- sha: c852dd587b83 -->

The `/admin` page. For each incident, newest first, it shows the title, the check, the state, the cause, the human minutes and the note, and a small form to classify it. It does not show the evidence, which keeps the page free of Kit data. ERB is HTML with Ruby inside `<% %>` (run) and `<%= %>` (run and print). See [views](../02-rails.md).

```erb
<% content_for :title, "Incidents" %>
<main class="admin">
  <%= render "admin/kit_connection", connection: @connection %>
  <h1>Incidents</h1>
  <% if @incidents.empty? %>
    <p>No incidents yet.</p>
  <% end %>
  <% @incidents.each do |incident| %>
    <article class="incident">
      <h2><%= incident.title %></h2>
      <p>
        <%= incident.check_id %>, <%= incident.state %>,
        cause: <%= incident.cause || "none yet" %>,
        human minutes: <%= incident.human_minutes || "not set" %>
      </p>
      <p><%= incident.note %></p>
      <%= form_with url: admin_incident_path(incident), method: :patch, local: true do |form| %>
        <%= form.label :cause, "Cause", for: "cause_#{incident.id}" %>
        <%= form.select :cause, Incident::CAUSES - [ "pending" ], { selected: (incident.cause unless incident.cause == "pending"), include_blank: "Choose a cause" }, id: "cause_#{incident.id}" %>
        <%= form.label :human_minutes, "Human minutes", for: "minutes_#{incident.id}" %>
        <%= form.number_field :human_minutes, value: incident.human_minutes, min: 0, max: 10_000, id: "minutes_#{incident.id}" %>
        <%= form.submit "Save" %>
      <% end %>
    </article>
  <% end %>
</main>
```

Sets the page title, renders the Kit connection panel with `@connection`, then lists the incidents as before.

### src/app/views/layouts/board.html.erb
<!-- sha: cc08d77729f8 -->

The page frame of the public board. A layout wraps every view of a controller, and `yield` is where the view goes. It is the application layout with three things taken out on purpose. See [layouts](../02-rails.md#layouts-per-controller).

```erb
<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <title><%= content_for(:title) || "Days Since" %></title>
    <meta name="viewport" content="width=device-width,initial-scale=1">
```

The doctype, the `lang="en"` that screen readers need, the character set, the title and the viewport tag that makes the page fit a phone. `content_for(:title)` is the title a view set, else "Days Since".

```erb
    <meta name="description" content="A public safety board for a small Kit app: days since Kit surprised us, days since we surprised ourselves, and every check, live.">
```

A short description for search results.

```erb
    <link rel="icon" href="/icon.png" type="image/png">
    <link rel="icon" href="/icon.svg" type="image/svg+xml">
    <link rel="apple-touch-icon" href="/icon.png">
```

The icons. They are plain files in `public/`.

```erb
    <%= stylesheet_link_tag :app %>
  </head>
```

The one stylesheet. There is no `csrf_meta_tags` (it writes the session and sets a cookie), no `csp_meta_tag` (the policy is a header) and no `javascript_importmap_tags`. The board needs no JavaScript. The `<body class="board-page">` line follows: the class makes the body a column so a short page still puts the footer at the bottom.

```erb
  <body class="board-page">
    <%= yield %>
  </body>
</html>
```

`<%= yield %>` is where `board/show.html.erb` goes: the header, the main part and the footer, as direct children of the body.

### src/app/views/admin/_kit_connection.html.erb
<!-- sha: 873973791905 -->

The panel at the top of `/admin`. It shows one of three states and never a token. `@connection` is set by `Admin::IncidentsController#index`.

```erb
<%# The Kit connection panel at the top of /admin. It shows facts about the connection, never a token. %>
<section class="kit-connection">
  <h2>Kit connection</h2>
  <% if connection.nil? %>
    <p>Not connected to Kit</p>
    <p><a href="<%= auth_kit_path %>">Connect to Kit</a></p>
  <% elsif connection.lost? %>
    <p>Kit connection lost</p>
    <p><a href="<%= auth_kit_path %>">Connect to Kit again</a></p>
  <% else %>
    <p>Connected to Kit account <%= connection.kit_account_id %></p>
    <p>Access token valid until <%= connection.expires_at.utc.strftime("%-d %b %Y %H:%M") %> UTC</p>
    <p>Refresh token reuse: <%= { true => "accepted", false => "refused" }.fetch(connection.refresh_reuse_accepted, "not tested yet") %></p>
  <% end %>
</section>
```

A section with three branches: no row gives "Not connected to Kit" and a link to `/auth/kit`; a lost row gives "Kit connection lost" and a link to connect again; an active row gives the account number, the expiry as a UTC time and the reuse flag in words (accepted, refused, not tested yet). Only these four facts are printed.

### src/app/views/auth/kit/expired.html.erb
<!-- sha: cd2cfcd9e2a6 -->

The page for a callback whose state did not match. It says the link expired and links back to `/auth/kit`. It is the same page for every kind of bad state, so it tells an attacker nothing.

```erb
<% content_for :title, "Sign-in link expired" %>
<main class="admin">
  <h1>This sign-in link expired. Start again.</h1>
  <p>The link you came back through is used up or was never started here. Nothing was connected.</p>
  <p><a href="<%= auth_kit_path %>">Start again</a></p>
</main>
```

`content_for :title` sets the page title the layout prints. The lines below are the plain text of the page and a link to start again.

### src/app/views/auth/kit/not_configured.html.erb
<!-- sha: 9a273dec8ce1 -->

Shown (HTTP 503) when `KIT_CLIENT_ID` or `KIT_REDIRECT_URI` is blank, so `/auth/kit` has nothing to redirect to.

```erb
<% content_for :title, "Kit sign-in is not configured" %>
<main class="admin">
  <h1>Kit sign-in is not configured here</h1>
  <p>Set KIT_CLIENT_ID and KIT_REDIRECT_URI, then try again.</p>
</main>
```

`content_for :title` sets the page title the layout prints. The lines below are the plain text of the page and a link to start again.

### src/app/views/auth/kit/refused.html.erb
<!-- sha: d428785aeadd -->

Shown (HTTP 422) when Kit answers `invalid_grant` for the code: the code was used, expired or belongs to another client.

```erb
<% content_for :title, "Kit said no" %>
<main class="admin">
  <h1>Kit said no</h1>
  <p>Kit did not approve the connection, or the approval was not valid any more. Nothing was connected.</p>
  <p><a href="<%= auth_kit_path %>">Start again</a></p>
</main>
```

`content_for :title` sets the page title the layout prints. The lines below are the plain text of the page and a link to start again.

### src/app/views/auth/kit/unavailable.html.erb
<!-- sha: 5f6ce8abbea3 -->

Shown (HTTP 502 or 503) when Kit times out, answers 5xx, or the connect calls fail. Nothing is stored, so trying again is safe.

```erb
<% content_for :title, "Kit is not answering" %>
<main class="admin">
  <h1>Kit is not answering right now</h1>
  <p>The connection was not stored. Wait a minute and try again.</p>
  <p><a href="<%= auth_kit_path %>">Try again</a></p>
</main>
```

`content_for :title` sets the page title the layout prints. The lines below are the plain text of the page and a link to start again.

