# app/views and app/assets

What the browser receives: HTML templates and the stylesheet.

### src/app/assets/stylesheets/application.css
<!-- sha: 709c09b6b66f -->

The one stylesheet. Propshaft serves it as written, with a fingerprint in the file name. It works on a 390 px phone and a wide desktop, in light and dark mode.

```css
/* One small stylesheet for the whole site. Propshaft serves it as it is: no build step. */
```

A comment explaining that there is no build step.

```css
:root {
  color-scheme: light dark;
  --ink: #1b1b1f;
  --paper: #fbfaf7;
  --muted: #5d5d66;
}
```

`:root` is the top element. These lines define CSS variables (`--ink`, `--paper`, `--muted`) for the three colours we use. `color-scheme: light dark` tells the browser we support both.

```css
@media (prefers-color-scheme: dark) {
  :root {
    --ink: #f1f0ec;
    --paper: #17171a;
    --muted: #a6a6b0;
  }
}
```

When the visitor's system is in dark mode, the same variables get dark values. Everything below uses the variables, so nothing else changes.

```css
body {
  margin: 0;
  background: var(--paper);
  color: var(--ink);
  font: 1.125rem/1.6 system-ui, sans-serif;
}
```

Base page style: no margin, our colours, and the system's own font at a comfortable size (`1.125rem` is a little over 18 px) with a line height of 1.6.

```css
.board {
  box-sizing: border-box;
  max-width: 40rem;
  min-height: 100vh;
  margin: 0 auto;
  padding: 3rem 1rem 1.5rem;
  display: flex;
  flex-direction: column;
}
```

The page column. `max-width: 40rem` keeps lines short on a wide screen and `margin: 0 auto` centres it. `min-height: 100vh` makes the column as tall as the window, and `display: flex` with `flex-direction: column` lets the footer be pushed to the bottom. The side padding of `1rem` keeps text off the edge of a phone.

```css
.board h1 {
  margin: 0 0 1rem;
  font-size: 2.5rem;
  line-height: 1.1;
}
```

The heading style: big, tight, with a little space below.

```css
.board footer {
  margin-top: auto;
  padding-top: 2rem;
  color: var(--muted);
  font-size: 0.9rem;
}
```

`margin-top: auto` pushes the footer to the bottom of the column. It uses the muted colour and a smaller size.

### src/app/views/board/show.html.erb
<!-- sha: decfff4b5757 -->

The coming-soon page. ERB is HTML with Ruby inside `<% %>` tags. See [views](../02-rails.md#views).

```erb
<% content_for :title, "Days Since" %>
```

`content_for :title, "Days Since"` stores the text "Days Since" under the name `:title`. The layout reads it for the browser tab title.

```erb
<main class="board">
  <h1>Days Since</h1>
  <p class="lede">Days since Kit surprised us: a public page, coming soon, that shows how a small Kit app stays healthy with almost no human time.</p>
  <footer>
    <p>Days Since is independent, not made by Kit.</p>
  </footer>
</main>
```

One `main` area with the page content: the name, the one line about what this is, and the footer. The footer says the project is independent and not made by Kit, because the owner promised that on the page. `script/live_checks.sh site` looks for exactly that wording.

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

