# app/controllers and app/helpers

Controllers receive a request and decide what to answer. See the [Rails chapter](../02-rails.md).

### src/app/controllers/application_controller.rb
<!-- sha: 2dbc62a95237 -->

The parent of every controller we write. It asks Rails to refuse very old browsers (`allow_browser versions: :modern`) and to refresh cached pages when the importmap changes. Shared controller code will go here later.

### src/app/controllers/board_controller.rb
<!-- sha: 339ba8b10467 -->

The controller for the public board: the HTML page at `/` and the same facts as JSON at `/incidents.json`. It is thin. Each action builds one `Board::Summary` and renders it. A controller is a class and each public method is an *action*. See [controllers](../02-rails.md#controllers).

```ruby
# The public board: the HTML page at / and the same facts as JSON at /incidents.json (CON-days-since-003 section 1,
# AS section 3). The controller is thin: it builds one Board::Summary and renders it. It reads and never writes.
#
# It is an ActionController::Base and not an ApplicationController, on purpose. ApplicationController refuses old
# browsers (allow_browser), and a public page that anyone should open from a phone must not answer 406. /admin keeps
# that gate. The board has no JavaScript, no form and no session, so it sets no cookie.
class BoardController < ActionController::Base
```

The comment explains the odd choice: this class inherits `ActionController::Base`, not `ApplicationController`. `ApplicationController` calls `allow_browser`, which answers 406 to old browsers. A public page that anyone should open from a phone must not do that. `/admin` keeps the gate. Because the board has no form, no script and no session, it also sets no cookie.

```ruby
  layout "board"

  # The board's own policy: nothing is allowed but its own stylesheet, its icons and data: images. It applies to
  # this controller only, so /admin, /up and Rails' error pages are untouched.
```

`layout "board"` picks `app/views/layouts/board.html.erb` instead of the default one. That layout has no CSRF tag (it would write a cookie) and no JavaScript.

```ruby
  content_security_policy do |policy|
    policy.default_src :none
    policy.style_src :self
    policy.img_src :self, :data
    policy.font_src :self
    policy.base_uri :none
    policy.form_action :none
    policy.frame_ancestors :none
  end
```

The Content Security Policy, set for this controller only. The browser is told what the page may load. `default_src :none` is the base rule: any kind of content that has no rule of its own is refused. Five kinds do have their own rule. `style_src :self` allows the page's own stylesheet. `img_src :self, :data` allows its own images and `data:` images. `font_src :self` allows its own fonts. `base_uri :none` forbids a `<base>` tag. `frame_ancestors :none` forbids any other site from putting this page in a frame. `form_action :none` is set on its own because it does not fall back to `default-src`: without it a form could post anywhere. Scripts, objects, media, connections and frames the page opens are not listed, so `default-src 'none'` refuses them. A policy in the controller leaves `/admin`, `/up` and Rails' error pages alone. See [CSP](../02-rails.md#content-security-policy-per-controller).

```ruby
  before_action :revalidate_every_time
```

A `before_action` runs before each action. This one sets the caching header.

```ruby
  def show
    @summary = Board::Summary.build
  end

  def incidents
    render json: Board::Summary.build.to_h
  end
```

`show` builds the summary and leaves it in `@summary`. Instance variables that start with `@` are handed to the template. `incidents` renders the same object as JSON. `render json:` writes the hash as a JSON body with the right content type. Both actions only read.

```ruby
  private

  # Cache-Control: max-age=0, public, must-revalidate. A reader or a CDN may keep the page but must ask again
  # each time; Rails' ETag then answers 304 when nothing changed.
  def revalidate_every_time
    expires_in 0, public: true, must_revalidate: true
  end
end
```

`expires_in 0, public: true, must_revalidate: true` sets `Cache-Control: max-age=0, public, must-revalidate`. Anyone may keep the page but must ask again each time. Rails' ETag middleware then answers `304 Not Modified` when nothing changed. That holds for the HTML page, whose bytes stay the same all day. `/incidents.json` carries `generated_at`, which changes every second, so its body (and ETag) is new almost every time and it practically never gets a 304. See [caching](../02-rails.md#cache-control-and-etag).

### src/app/helpers/application_helper.rb
<!-- sha: f77fac5ea412 -->

An empty module for view helper methods that every template can use. Nothing in it yet.

### src/app/controllers/webhooks_controller.rb
<!-- sha: 50ab6be7d1dc -->

The one door Kit uses to send us events: `POST /webhooks/kit`. It is authenticated by signature only. The order of work is fixed by the contract (CON-days-since-002 section 1): size, signature, parse, insert, enqueue, answer. Background: [raw body or parsed params](../02-rails.md#raw-body-or-parsed-params-slice-1), [skipping CSRF](../02-rails.md#skipping-csrf-for-one-action) and the [webhook flow](../04-our-app.md#the-flow-of-a-kit-webhook-slice-1).

```ruby
class WebhooksController < ActionController::Base
  wrap_parameters false
  skip_forgery_protection only: :create
```

The class inherits `ActionController::Base`, not `ApplicationController`. `ApplicationController` has `allow_browser`, which answers an HTML 406 page to an old browser user agent before our code runs. This endpoint may only answer JSON. It is also not `ActionController::API`, because that class has no forgery protection, so "we skip it for one action" would mean nothing. `wrap_parameters false` stops Rails from copying parsed JSON under another key. `skip_forgery_protection only: :create` turns the CSRF token check off for this action alone, because Kit cannot send a token and the signature does that job.

```ruby
  def process_action(*)
    request.request_parameters = {}
    super
  end
```

`process_action` is the Rails method that runs an action, including the logging around it. Rails builds the `Parameters:` log line there, and to do that it parses a JSON body, even an unsigned one. We override the method and first set the already-parsed body to an empty hash, then call `super` (the original). Rails then finds nothing to parse or log. `(*)` means "accept any arguments and pass them on"; `super` with no brackets passes the same arguments. This is surprise one in the [Rails chapter](../02-rails.md#surprises-so-far-rails) and DIS-days-since-002.

```ruby
  def create
    return refuse(413, "too_large") if declared_length > Webhooks::Signature::MAX_BODY_BYTES

    raw = request.raw_post # read once; everything below uses this string
    return refuse(413, "too_large") if raw.bytesize > Webhooks::Signature::MAX_BODY_BYTES
```

Step 1, size. We read the `Content-Length` header (a number, so nothing is read) and refuse a body that says it is over 1 MiB. `return refuse(...) if ...` is Ruby's early exit. Then the body is read once with `request.raw_post` into the variable `raw`. A body sent in chunks has no length, so we count its bytes too (`bytesize`, not `length`, which would count characters).

```ruby
    case Webhooks::Signature.verify(header: request.headers["X-Kit-Signature"], raw_body: raw)
    when :stale then return refuse(401, "stale")
    when :bad_signature then return refuse(401, "bad_signature")
    end
```

Step 2, signature. `verify` answers one of three symbols. `case ... when` picks the branch; `:ok` matches neither branch, so the code carries on.

```ruby
    delivery = parse(raw)
    return refuse(400, "malformed") unless delivery && Webhooks::Shapes::DELIVERY.valid?(delivery)
```

Step 3, parse. Only now do we parse. `parse` answers `nil` for anything that is not valid JSON. The result must also match the delivery schema (an object with `delivery_id` and 1 to 100 well-formed events).

```ruby
    result = Webhooks::Ingest.call(delivery)
    render json: { received: result.received, duplicates: result.duplicates }
  end
```

Steps 4 to 6. `Ingest` stores the new events and queues the job. The answer is `200` with the counts. `render json:` turns a hash into JSON and sets the content type.

```ruby
  def declared_length
    request.get_header("CONTENT_LENGTH").to_i
  end
```

Reads the raw header from the Rack environment. We do not use `request.content_length` because, when the request has a Transfer-Encoding header (chunked), Rails reads the whole body to answer it [E1 actionpack 8.1.4.1, `request.rb`]. `nil.to_i` is `0`, so a missing header counts as zero.

```ruby
  def parse(raw)
    text = raw.dup.force_encoding(Encoding::UTF_8)
    return nil unless text.valid_encoding?

    JSON.parse(text)
  rescue JSON::ParserError
    nil
  end
```

`raw_post` comes back as binary bytes. We copy it (`dup`), label the copy as UTF-8, and give up if the bytes are not valid UTF-8, because invalid bytes in a string are a "malformed" body, not a crash. `rescue JSON::ParserError` catches bad JSON and bodies nested too deep (`NestingError` is a kind of `ParserError`) and answers `nil`. A method body can have its own `rescue`, like `try/catch` around the whole function.

```ruby
  def refuse(status, error)
    id = request.headers["X-Kit-Delivery"].to_s
    id = "unknown" unless id.match?(/\A[0-9]{1,12}\z/)
    logger.info("webhook refused status=#{status} error=#{error} delivery=#{id}")
    render json: { error: error }, status: status
  end
```

Every refusal goes through here. The log line carries only the delivery number, and only if it is 1 to 12 digits (`\A` and `\z` are the true start and end of the string). A header can hold anything, such as a newline or an email, so anything else is logged as `unknown`. No body text is ever logged. The answer is one of the four error bodies in the contract.

### src/app/controllers/admin/base_controller.rb
<!-- sha: 54ab2a6c5bde -->

The parent of every page under `/admin`. It asks for HTTP basic auth (user `admin`, password from `ADMIN_PASSWORD`), compares in constant time, allows ten requests a minute per address, and tells browsers not to cache. Background: [controllers](../02-rails.md) and the [Ruby chapter](../01-ruby.md).

```ruby
module Admin
```

`module Admin` is a namespace. A module groups names so `Admin::BaseController` cannot clash with another `BaseController`. Rails also maps the folder `controllers/admin/` to this module name.

```ruby
  # Everything under /admin (CON-days-since-003 section 3, sprint review resolution 16). HTTP basic auth: user
  # "admin" and the password in ADMIN_PASSWORD, both compared in constant time, and at most ten requests a minute
  # per address (429 after that). The password is asked before the CSRF token, so a stranger always gets 401. CSRF
  # protection stays on for whoever has the password. In production a blank or unset ADMIN_PASSWORD refuses every
  # request; in development and test the default is "dev" (SPEC section 5.3). An empty password is refused
  # everywhere.
```

A comment block. It says what the class is for and names the rules it follows: the contract section, the sprint review resolution, the ten requests a minute, that the password is asked before the CSRF token, and that a blank password in production refuses everything.

```ruby
  class BaseController < ApplicationController
    USERNAME = "admin".freeze
    DEV_PASSWORD = "dev".freeze
```

`class BaseController < ApplicationController` makes a class that inherits everything from `ApplicationController` (which keeps CSRF protection on). The two constants are the fixed user name and the development password. `.freeze` makes a string unchangeable, so no code can edit it by mistake.

```ruby
    # Ten requests a minute per address, counted before the password is checked, so a flood of guesses is slowed
    # down. Rails 8 counts in the controller cache store (solid_cache in production).
    rate_limit to: 10, within: 1.minute
```

`rate_limit` is a Rails 8 line. It counts requests per address in the controller cache store and answers `429 Too Many Requests` after ten in one minute. It is declared before the auth step, so wrong guesses count too. That is the point: guessing the password must be slow. In tests the store is a memory store, which `rails_helper` empties before each example.

```ruby
    # Rails adds the CSRF check first. It is taken off here and put back after the password check, so that no
    # password gets 401 and not 422 (AC-052, I-07).
    skip_forgery_protection
    before_action :no_store
    before_action :authenticate
    protect_from_forgery with: :exception
```

Order matters here (AC-052, I-07). Rails puts the CSRF check first, so a stranger with no token got 422 before anyone asked for a password. `skip_forgery_protection` removes that check. `before_action` runs a method before every action in this controller and in every controller that inherits from it: first `no_store`, then `authenticate`. Then `protect_from_forgery with: :exception` puts the CSRF check back, after the password. No password gives 401. The right password and no token gives 422 (`InvalidAuthenticityToken`). If a before action answers the request (the way `request_http_basic_authentication` does), the action never runs.

```ruby
    private
```

`private` means every method below it can only be called from inside the class.

```ruby
    def no_store
      response.headers["Cache-Control"] = "no-store"
    end
```

`no_store` sets the response header `Cache-Control: no-store`. A browser or proxy must not keep an admin page, so the next person on the machine cannot read it from the cache.

```ruby
    def authenticate
      expected = expected_password
      allowed = authenticate_with_http_basic do |user, password|
        # & and not &&: both compares always run.
        expected.present? & password.present? & secure_equal?(user, USERNAME) & secure_equal?(password, expected.to_s)
      end
      request_http_basic_authentication("Days Since admin") unless allowed
    end
```

`authenticate` is the gate. `authenticate_with_http_basic` is a Rails helper. It reads the `Authorization` header, decodes the user and password, and runs our block. The block must answer true or false. Inside it, `&` (a single ampersand) is used instead of `&&`. With `&&` Ruby stops at the first false and the work done would show how far a guess got. With `&` all four checks always run. If the answer is not true, `request_http_basic_authentication` sends `401` and the browser asks for the password.

```ruby
    def expected_password
      configured = ENV["ADMIN_PASSWORD"].to_s
      return configured unless configured.strip.empty?

      Rails.env.production? ? nil : DEV_PASSWORD
    end
```

`expected_password` is `ADMIN_PASSWORD` when it has text. A blank or missing one gives `nil` in production, which `authenticate` then refuses for every request, and `"dev"` in development and test (SPEC section 5.3). `x ? a : b` is the short if-else.

```ruby
    def secure_equal?(given, expected)
      ActiveSupport::SecurityUtils.secure_compare(given.to_s, expected)
    end
```

`secure_compare` is Rails' constant-time string compare: it takes the same time whether the first or the last character differs. Plain `==` can leak how many characters matched. `to_s` turns `nil` into an empty string, so a missing value cannot raise.

```ruby
  end
end
```

The `end`s close the class and the module.

### src/app/controllers/admin/incidents_controller.rb
<!-- sha: 8b746765e0b7 -->

The owner's list of incidents (`GET /admin`) and the one write the owner makes (`PATCH /admin/incidents/:id`): a cause and, optionally, the human minutes. The body is checked against the `ADMIN_CLASSIFY` JSON schema, never by hand-written rules. Background: [controllers](../02-rails.md).

```ruby
require "json_schemer"
```

`require "json_schemer"` loads the gem that validates JSON against a JSON Schema. A blank line follows, as Ruby style asks.

```ruby
module Admin
```

The same `Admin` namespace as the base controller.

```ruby
  # The owner's list of incidents, and the one write the owner makes: a cause and, optionally, the human minutes
  # (CON-days-since-003 section 3, AS section 4). The body is checked against the ADMIN_CLASSIFY schema, not by
  # hand. A JSON body is checked as it comes, so an extra key is refused. A form body is first reduced to the two
  # known fields, an empty minutes field meaning absent and digits becoming an integer.
  class IncidentsController < BaseController
    CLASSIFY = JSONSchemer.schema(Rails.root.join("config/contracts/admin_classify.schema.json"))
```

`IncidentsController` inherits from `BaseController`, so it gets the password check, the rate limit and `no-store` for free.

```ruby
    def index
      @incidents = Incident.order(opened_at: :desc, id: :desc)
      @connection = KitConnection.current
    end
```

Loads the incidents as before, and now also `@connection`, the row the Kit panel at the top of the page shows.

```ruby
    def update
      incident = Incident.find_by(id: params[:id])
      return head(:not_found) unless incident

      body = classify_body
      problems = body.is_a?(Hash) ? failing_paths(body) : [ "" ]
      return render(json: { error: "invalid", paths: problems }, status: :unprocessable_content) if problems.any?

      incident.update!({ cause: body["cause"], classified_at: Time.current }.merge(body.slice("human_minutes")))
      respond_to_update(incident)
    end
```

`update` is the classify action. It finds the row (`find_by` answers `nil` when there is none, where `find` would raise) and answers `404` with `head(:not_found)`. Then it reads the body and collects the problems. If the body is not a hash at all, the problem list is one empty path `""`. Any problem gives `422` with a JSON body naming the failing paths, and nothing is saved. Only a valid body reaches `update!`, which saves the cause, the time it was classified, and the minutes when given. `merge` adds the minutes only when the body had them (`slice` keeps only the named keys).

```ruby
    private
```

`private` again: the helpers below are not actions.

```ruby
    def respond_to_update(incident)
      if request.format.json? || request.content_type.to_s.include?("json")
        render json: { id: incident.id, cause: incident.cause, human_minutes: incident.human_minutes }
      else
        redirect_to admin_path
      end
    end
```

`respond_to_update` answers a JSON caller with the new values and a form caller with a redirect back to the list. `redirect_to admin_path` uses the route name from `config/routes.rb`.

```ruby
    def classify_body
      return JSON.parse(request.raw_post) if request.content_type.to_s.include?("json")

      form = params.permit(:cause, :human_minutes).to_h
      minutes = form["human_minutes"].to_s
      form.delete("human_minutes")
      form["human_minutes"] = minutes.match?(/\A[0-9]+\z/) ? minutes.to_i : minutes unless minutes.empty?
      form
    rescue JSON::ParserError
      nil
    end
```

`classify_body` returns the body as a hash. For JSON it parses the raw text (`request.raw_post`). For a form it takes the two permitted fields with `params.permit`. Browsers send the minutes as text, so an empty field means "not given" and digits become a number (`to_i`) before the schema sees them. A bad JSON text raises `JSON::ParserError`, and the `rescue` at the end of the method turns that into `nil`, which `update` treats as an invalid body. A `rescue` on a `def` covers the whole method.

```ruby
    # The JSON pointers of what the schema refuses, plus the missing key itself ("/cause").
    def failing_paths(body)
      CLASSIFY.validate(body).flat_map do |error|
        missing = Array(error.dig("details", "missing_keys")).map { |key| "#{error['data_pointer']}/#{key}" }
        [ error["data_pointer"], *missing ]
      end.uniq
    end
  end
end
```

`failing_paths` asks the schema for its errors and turns each into a JSON pointer such as `/cause`. When the schema complains that a key is missing, the pointer of the object alone is not enough, so the missing key is added too (`"#{pointer}/#{key}"`). `flat_map` joins the lists, `uniq` drops repeats. The browser or a script can show exactly which field was wrong.

### src/app/helpers/board_helper.rb
<!-- sha: 1ce1421ec89a -->

View helpers for the board: every text format the page uses, in one place, always in UTC. A helper module is a bag of methods that every template can call. See [helpers](../02-rails.md#helpers).

```ruby
module BoardHelper
  CAUSE_LABELS = { "kit" => "Kit", "ours" => "us", "infra" => "infrastructure", "pending" => "cause pending" }.freeze
  STATUS_WORDS = { "pass" => "pass", "fail" => "fail", "error" => "error", "never_run" => "not run yet" }.freeze
  MINUTES_PER_DAY = 1440
```

Constants for the cause names and status words. A cause we do not know is shown as it is, never hidden (the gotcha pack says unknown values must degrade visibly).

```ruby
  # "29 Nov 2026". Always UTC, whatever Time.zone is.
  def board_date(time) = time.getutc.strftime("%-d %b %Y")

  # "29 Nov 2026, 14:15 UTC".
  def board_datetime(time) = time.getutc.strftime("%-d %b %Y, %H:%M UTC")

  # The machine value of a <time> tag: whole seconds and a Z, as in the JSON.
  def board_iso(time) = time.getutc.iso8601
```

`board_date` and `board_datetime` use `getutc`, so the output is the same under any `Time.zone`. `%-d` is a day without a leading zero. `board_iso` is the machine value for a `<time datetime>` attribute.

```ruby
  # "0 days", "1 day", "3 days".
  def day_count(count) = "#{count} #{count == 1 ? 'day' : 'days'}"

  # "15 min", "1 h 5 min", "2 days 3 h". Nil means the incident is still open.
  def time_to_fix(minutes) = minutes.nil? ? "still open" : minutes_text(minutes)

  # "45 ms" under one second, "1.2 s" above.
  def check_duration(milliseconds) = milliseconds < 1000 ? "#{milliseconds} ms" : format("%.1f s", milliseconds / 1000.0)

  # The owner's minutes, or a plain note that they are not in yet.
  def human_minutes_text(minutes) = minutes.nil? ? "not recorded yet" : minutes_text(minutes)
```

`day_count` writes "0 days", "1 day", "3 days". `time_to_fix` writes minutes, or "still open" for `nil`. `check_duration` writes milliseconds under one second and seconds with one decimal above. `human_minutes_text` says "not recorded yet" for `nil`. `format("%.1f s", x)` is Ruby's `sprintf`.

```ruby
  # An open incident with no cause is still being looked at. A cause we do not know is shown as it is.
  def cause_label(cause) = cause.nil? ? "investigating" : CAUSE_LABELS.fetch(cause, cause.to_s)

  def status_word(status) = STATUS_WORDS.fetch(status, status.to_s)
```

`cause_label` gives Kit, us, infrastructure, cause pending, and "investigating" for an open incident with no cause. `status_word` gives pass, fail, error, and "not run yet" for `never_run`. `Hash#fetch` with a second argument is the default for a missing key.

```ruby
  SIGN_TITLES = { kit: "Days since Kit surprised us", ours: "Days since we surprised ourselves" }.freeze

  # The fixed title of a sign. An unknown name raises, so a typo cannot draw a blank sign.
  def sign_title(name) = SIGN_TITLES.fetch(name)

  # [the value for data-status, the words] of one check row. When the Kit connection is lost, the token_health row says
  # so in place of its last status. Every other row, and every other connection state, shows the stored status.
```

`SIGN_TITLES` holds the two fixed sign titles. `sign_title(name)` uses `Hash#fetch` with no default, so an unknown name raises `KeyError` and a typo cannot draw a blank sign. The view and the accessible name both use it, so the title is written once.

```ruby
  def check_status(row, connection)
    return [ "lost", "Kit connection lost" ] if connection == :lost && row.id == "token_health"

    [ row.status, status_word(row.status) ]
  end
```

`check_status(row, connection)` returns two values in an array: the `data-status` word and the words shown. `return [...] if` is an early return with a guard: when the Kit connection is lost and the row is `token_health`, the row says "Kit connection lost" in place of its last status. Any other row, and any other connection state, shows the stored status through `status_word`. The view takes the pair apart with `status_key, status_text = check_status(...)`, which is Ruby's multiple assignment, like array destructuring in TypeScript or tuple unpacking in Python.

```ruby
  # "2026-11" becomes "November 2026".
  def month_name(label) = Date.strptime(label, "%Y-%m").strftime("%B %Y")

  # The accessible name of a sign: "Days since Kit surprised us: 1 day, ok".
  def sign_name(title, days, state) = "#{title}: #{day_count(days)}, #{state}"
```

`month_name` turns "2026-11" into "November 2026". `sign_name` builds the accessible name of a sign, for example "Days since Kit surprised us: 1 day, ok". Screen readers read it from the `aria-label`.

```ruby
  # Only a link to GitHub is made a link. Anything else, such as a javascript: address, is shown as text.
  def github_issue_link?(url) = url.to_s.start_with?("https://github.com/")
```

`github_issue_link?` is true only for an address that starts with `https://github.com/`. A `javascript:` address would run code when clicked, so anything else is shown as plain text.

```ruby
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
```

`minutes_text` splits minutes into days, hours and minutes with `divmod` (quotient and remainder at once). It shows days and hours when there is a day, hours and minutes when there is an hour, and minutes otherwise. `compact` drops the `nil` parts and `join(" ")` glues the rest.

### src/app/controllers/auth/kit_controller.rb
<!-- sha: d77b9544d026 -->

The two OAuth routes. `authorize` sends the owner to Kit's consent screen with a fresh single-use `state`; `callback` checks the state, swaps the code for tokens through `Kit::TokenManager.connect!` and returns to `/admin`. It inherits the Basic Auth of `Admin::BaseController`, except that `callback` skips it: Kit's redirect carries no password, and the state is the proof. See [OAuth](../03-kit.md).

```ruby
module Auth
```

`module Auth` is a namespace for the controller, so the file is `auth/kit_controller.rb`.

```ruby
  # The OAuth connect flow (CON-001 section 1.2). /auth/kit starts it and needs the admin password, so a stranger
  # cannot connect their own Kit account. The callback is the address Kit sends the browser back to: it cannot carry
  # a password, so the single-use state nonce is its only guard. Nothing here ever shows a token, a code or a state.
  class KitController < Admin::BaseController
    skip_before_action :authenticate, only: :callback
```

The class and its filters. `skip_before_action :authenticate, only: :callback` leaves `callback` open to Kit's redirect. The `rescue_from` lines map each Kit error to a page: `InvalidGrant` to 422 "refused", `Unavailable` and `RateLimited` to 503, any other `Kit::Error` to 502.

```ruby
    # Put a fresh random state in the session and send the browser to Kit's consent screen.
    def authorize
      return render(:not_configured, status: 503) unless Kit::OAuth.configured?

      state = SecureRandom.urlsafe_base64(32)
      session[:kit_oauth_state] = state
      redirect_to Kit::OAuth.authorize_url(state: state), allow_other_host: true
    end
```

`authorize` makes a random state, stores it in the session, and redirects to `Kit::OAuth.authorize_url`. `allow_other_host: true` is needed because the host is Kit's; it is the only place in `app/` that has it, and a spec checks that.

```ruby
    def callback
      stored = session.delete(:kit_oauth_state) # single use: gone whether or not it matches
      return render(:expired, status: 422) unless state_matches?(params[:state], stored)
      return render(:refused, status: 422) if params[:error].present? # the owner clicked deny; nothing is echoed
      return render(:expired, status: 422) if params[:code].blank?

      Kit::TokenManager.connect!(code: params[:code].to_s)
      redirect_to admin_path
    rescue Kit::InvalidGrant
      render :refused, status: 422
    rescue Kit::Unavailable, Kit::RateLimited
      render :unavailable, status: 503
    rescue Kit::Error
      render :unavailable, status: 502
    end
```

`callback` takes the stored state out of the session first (`session.delete`, so it works once), compares with `state_matches?`, and only then calls `connect!` with the code. A wrong, missing or reused state, a denial from Kit, or a missing code all show the "expired" page and call Kit zero times. A good connect redirects to `admin_path` and nothing else.

```ruby
    private
```

Everything below is private.

```ruby
    def state_matches?(given, stored)
      return false if given.blank? || stored.blank?

      secure_equal?(given.to_s, stored.to_s)
    end
  end
end
```

`secure_equal?` compares in constant time so the answer cannot be guessed from timing, and two blank strings never match.

