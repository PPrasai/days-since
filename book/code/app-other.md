# app/javascript, app/jobs, app/mailers, app/models

Folders Rails creates for us. We have not put our own code in them yet.

### src/app/javascript/application.js
<!-- sha: d3f3d1b31962 -->

The JavaScript entry point. It loads Turbo (fast page changes without a full reload) and our Stimulus controllers. The importmap in `config/importmap.rb` says where those come from, so there is no build step.

### src/app/javascript/controllers/application.js
<!-- sha: b5836315bab7 -->

Starts Stimulus, the small JavaScript framework Rails uses, and makes it available to the other controllers. Generated. We do not edit it.

### src/app/javascript/controllers/hello_controller.js
<!-- sha: a85435d6127f -->

A sample Stimulus controller that Rails creates so you can see how they work. Nothing on our page uses it. We may delete it later.

### src/app/javascript/controllers/index.js
<!-- sha: a2d8f59d301f -->

Finds every `*_controller.js` file in this folder and registers it with Stimulus. Generated. We do not edit it.

### src/app/jobs/application_job.rb
<!-- sha: d51e12500752 -->

The parent of every background job we write. It is empty, apart from comments about retrying jobs. `ProcessDeliveryJob` (Slice 1) is the first real one.

### src/app/jobs/concerns/kit_retry.rb
<!-- sha: 30463e563e6a -->

The retry rule for any job that calls Kit. It is a Rails concern (a module a class can `include` to pick up shared behaviour), so `ProcessDeliveryJob` and `TagMilestoneJob` share one rule instead of two copies.

```ruby
# The retry rule for a job that calls Kit (SPEC section 5.3, CON-days-since-001 section 7). When Kit answers 429 or is
# not answering (5xx, timeout), the job runs again later: the first try plus three retries, four tries in all. The wait
# doubles from 5 seconds (5, 10, 20) and is never shorter than the Retry-After Kit sent, so a 429 without the header
# waits the client default of 60 seconds. After the fourth try the error is raised, so the job lands in Solid Queue's
# failed table where /admin can see it. Every other Kit error is not retried, because waiting cannot fix it.
#
# The same module also withholds Kit's error text. Kit's 401 or 422 text can hold a name or an email, and Active Job writes
# the error message to the log while Solid Queue stores it in the failed table. So any Kit::Error that leaves perform is
# raised again with a fixed message. exception(msg) copies the error, so its class, status and retry_after stay.
#
# This is not retry_on with a lambda, because Active Job hands such a lambda only the try number, not the error, so it
# could not read Retry-After, and retry_on adds random jitter that a spec cannot pin.
```

A comment block. It gives the rule in numbers: four tries in all (the first run plus three retries), waits of 5, 10 and 20 seconds, and never shorter than the `Retry-After` Kit sent. It also says why this is not Rails' ready-made `retry_on`: that macro hands a wait lambda only the try number, so the lambda could not read `Retry-After` from the error, and `retry_on` adds random jitter, which a spec cannot pin to exact seconds. The middle paragraph is the second job of this file: both jobs hide what Kit wrote, so the hiding lives here once.

```ruby
module KitRetry
  extend ActiveSupport::Concern
```

`module KitRetry` is a plain Ruby module. `extend ActiveSupport::Concern` turns it into a concern: a concern lets the module run a block (the `included do` further down) in the context of the class that includes it, which a bare module cannot do cleanly. Read about it in the Rails guides under "ActiveSupport::Concern".

```ruby
  MAX_TRIES = 4
  FIRST_WAIT_S = 5
```

Two constants. `MAX_TRIES = 4` and `FIRST_WAIT_S = 5` are written in capitals, which is how Ruby spells a constant. Putting the numbers here gives them one home, so the spec and the code cannot drift apart.

```ruby
  # tries is how many times the job has run so far, this run included. Seconds, never below the error's retry_after.
  def self.wait_for(tries, error)
    [ FIRST_WAIT_S * 2**(tries - 1), error.respond_to?(:retry_after) ? error.retry_after : 0 ].max
  end
```

`def self.wait_for` is a method on the module itself, called as `KitRetry.wait_for(...)`. `tries` is how many times the job has run. `FIRST_WAIT_S * 2**(tries - 1)` is 5 on the first try, 10 on the second and 20 on the third (`**` is the power operator). The `[a, b].max` picks the larger of that and the error's `retry_after`. `error.respond_to?(:retry_after)` is a safety check: only `Kit::RateLimited` has that method, and a 503 does not, so for it the second number is 0. With no header a 429 carries the client default of 60, so it waits 60 seconds each time. The result is plain seconds, which `retry_job` takes.

```ruby
  included do
    around_perform do |_job, block|
      block.call
    rescue Kit::Error => e
      raise e.exception("#{e.class.name}, Kit's text withheld")
    end

    rescue_from(Kit::RateLimited, Kit::Unavailable) do |error|
      raise error if executions >= MAX_TRIES

      retry_job(wait: KitRetry.wait_for(executions, error), error: error)
    end
  end
```

`included do ... end` runs when a class does `include KitRetry`, as if its body were typed inside that class.

`around_perform` is an Active Job callback that wraps the job's `perform`. The block gets the job (`_job`, not used, the underscore says so) and `block`, which stands for the real `perform`. `block.call` runs it. A `rescue` can sit directly inside a `do ... end` block in Ruby, so no `begin` is needed. If `perform` raises a `Kit::Error`, the error is raised again with a fixed message: the class name and the words "Kit's text withheld". `e.exception("...")` is a built-in Ruby method that returns a copy of the same exception with a new message, so the class, the `status` and the `retry_after` stay. That matters, because the retry rule below still has to see a `Kit::RateLimited` as a `Kit::RateLimited`. Kit's own text can hold a name or an email, so it never reaches the log or the failed table. `ProcessDeliveryJob` needs this too: the detector it calls reads Kit and can meet a 401.

`rescue_from(Kit::RateLimited, Kit::Unavailable) do |error| ... end` is an Active Job feature: when `perform` raises one of those two error classes, the block runs with the error instead of the error escaping. `executions` is Active Job's count of how many times this job has started, including the current run. `raise error if executions >= MAX_TRIES` gives up on the fourth try by raising the original error, which sends the job to Solid Queue's failed table where /admin shows it. Otherwise `retry_job(wait:, error:)` puts the same job back on the queue to run again after the wait. Any other Kit error has no handler here, so it is raised at once and never retried.

```ruby
end
```

The `end` closes the module.

### src/app/jobs/tag_milestone_job.rb
<!-- sha: f665bba49f11 -->

The background job that tags one subscriber in Kit after a milestone row has been recorded. `Milestones::Detector` writes the row and queues this job with the row's id. This job does the slow part, the calls to Kit.

```ruby
# Tags the subscriber who reached a milestone (SPEC section 5.3, AS section 3). Milestones::Detector inserts the row and
# queues this job with the row's id; this job makes the Kit calls and stores tagged_at. To run it again by hand for a
# stuck row: bin/rails runner "TagMilestoneJob.perform_later(MILESTONE_ID)" with the real id. A row that is already
# tagged, or gone, is skipped without a Kit call, so a second run is harmless. Rate limits and outages are retried
# (KitRetry); anything else raises at once and shows in the failed table.
# KitRetry also swaps Kit's error text for a fixed message before it reaches the log.
```

A comment block. The last line points to `KitRetry` for the hidden error text. It also says how to run a stuck milestone again by hand with `bin/rails runner`, using the row's real id. Running it twice is safe because a tagged row is skipped.

```ruby
class TagMilestoneJob < ApplicationJob
  include KitRetry
```

`class TagMilestoneJob < ApplicationJob` makes a job class. `include KitRetry` pulls in the shared retry rule from `app/jobs/concerns/kit_retry.rb`, so a 429 or an outage is retried and nothing else is, and Kit's error text is hidden.

```ruby
  # A burst queues up to three of these jobs and Solid Queue runs three worker threads. Run side by side, each could list
  # no tag and create it, and Kit's answer for a duplicate name is not captured. So they run one at a time. The key is the
  # same for every row, because the tag is one per account. A blocked job waits until the running one has finished, and then
  # finds the tag already made.
  limits_concurrency to: 1, key: ->(_milestone_id) { "kit_milestone_tag" }
```

`limits_concurrency` is a Solid Queue setting on a job class. `to: 1` lets only one job of this kind run at a time. `key:` says which jobs count as the same kind. Here it is a lambda (`->(_milestone_id) { ... }`, a small unnamed function) that takes the job's argument and ignores it, then always answers the same text, `"kit_milestone_tag"`. So every `TagMilestoneJob` shares one key, whatever row it has, and the three jobs of a burst run in a row. The reason is the tag in Kit: with two jobs side by side, both could see no tag and both create one. After the first has made it, the next one lists the tags and finds it. The test adapter does not enforce this, so a spec reads the two settings, and a second spec runs three jobs in a row and checks that Kit is asked to create the tag once.

```ruby
  # The Detector queues this job right after its insert has committed. Never defer the enqueue to a later commit.
  self.enqueue_after_transaction_commit = false
```

`self.enqueue_after_transaction_commit = false` is a class-level setting that Rails 8.1 added to Active Job. Its default is to hold a job back until an open database transaction commits. Our other jobs turn that off, and so does this one, because the detector queues it straight after its insert, and a test or a caller inside a transaction should still see the job queued at once.

```ruby
  def perform(milestone_id)
```

The `perform` method is what Solid Queue calls when the job runs. Its argument is only the row id, never the subscriber or any Kit data, so nothing private sits in the queue table.

```ruby
    milestone = Milestone.find_by(id: milestone_id)
    return if milestone.nil? || milestone.tagged_at
```

`Milestone.find_by(id: milestone_id)` returns the row or `nil` (unlike `find`, which raises). `return if milestone.nil? || milestone.tagged_at` stops quietly when the row is gone or already has a `tagged_at`. That is what makes a second run harmless.

```ruby
    client = Kit::Client.new(access_token: Kit::TokenManager.fresh_token)
```

`Kit::TokenManager.fresh_token` returns a valid access token and refreshes it first if less than 24 hours remain. `Kit::Client.new(access_token:)` builds the Kit client with that token. The token lives only in these two lines.

```ruby
    tagged = Milestones::Tagger.call(client: client, subscriber_id: milestone.kit_subscriber_id)
    milestone.update!(tagged_at: tagged.tagged_at)
```

`Milestones::Tagger.call` finds or creates the tag and tags the subscriber, and returns a small value with `tagged_at`. `milestone.update!(tagged_at: ...)` writes that time to the row; the bang `!` makes it raise if the save fails rather than return `false`.

```ruby
end
```

The final `end` closes the class. There is no `rescue` in this job any more: hiding Kit's error text moved into `KitRetry`, so both Kit jobs share it.

### src/app/mailers/application_mailer.rb
<!-- sha: 51b58ee6215d -->

The parent of every mailer. Days Since sends no email, so this file stays unused. It exists because Rails creates it.

### src/app/models/application_record.rb
<!-- sha: 12bf7d0eaefc -->

The parent of every database model. Each model we add later inherits from it. Nothing else lives here yet.

### src/app/jobs/process_delivery_job.rb
<!-- sha: cd48cbf2074d -->

The background job that runs after `Webhooks::Ingest` has stored new events (CON-days-since-002 section 2.2). A job is work done outside the request. See [Solid Queue](../02-rails.md#solid-queue-and-the-dev-queue-database) and [jobs must be safe to run twice](../02-rails.md#jobs-must-be-safe-to-run-twice).

```ruby
class ProcessDeliveryJob < ApplicationJob
  include KitRetry

  self.enqueue_after_transaction_commit = false

  def perform(event_ids)
    rows = WebhookEvent.where(kit_event_id: event_ids, processed_at: nil).index_by(&:kit_event_id)
    unknown_types = Set.new
```

`include KitRetry` (Slice 3) adds the shared retry rule from `app/jobs/concerns/kit_retry.rb`: when the milestone detector's Kit read answers 429 or 5xx, the whole job is run again after 5, 10 and 20 seconds (longer when Kit sends `Retry-After`), four tries in all. `self.enqueue_after_transaction_commit = false` keeps the enqueue inside the transaction in `Webhooks::Ingest` (see below). `perform` is the method Active Job calls. It receives Kit event ids (UUID strings), not database ids. `where(... processed_at: nil)` keeps only rows that have not been processed, which is what makes a re-run harmless. `index_by(&:kit_event_id)` turns the list into a hash from event id to row (`&:kit_event_id` is shorthand for "call `kit_event_id` on each item"). `Set.new` is a collection with no repeats, used below to log once per type.

```ruby
    event_ids.uniq.filter_map { |id| rows[id] }.each do |event|
      handle(event, unknown_types)
      event.update!(processed_at: Time.current)
    end
  end
```

We go through the ids in the order given, skip repeats (`uniq`) and ids with no unprocessed row (`filter_map` keeps only the non-`nil` results). For each event we run the handlers first and set `processed_at` after. If a handler raises, `update!` is never reached, the exception leaves the job (Solid Queue puts it in its failed table, so the failure is visible), and this event and every later one stay unprocessed. A re-run starts from them. Slice 1 had no retry on purpose. Slice 3 adds one for exactly two errors, a Kit rate limit and a Kit outage, through `KitRetry`; every other error still leaves the job at once and shows in the failed table. The retry is safe because a re-run only touches events that are still unprocessed.

```ruby
  def handle(event, unknown_types)
    case event.event_type
    when "subscriber.created"
      Milestones::Detector.call(event)
      Canary::RoundTrip.observe(event)
    when "subscriber.tag_added"
      # Recorded only. ...
    else
      logger.info("webhook event type #{event.event_type.inspect} has no handler") if unknown_types.add?(event.event_type)
    end
  end
```

The dispatch table from the contract. A new subscriber goes to the milestone detector and then the canary round-trip check, in that order. A tag event is stored and nothing else happens. Any other type is stored too and logged, once per type per run (`Set#add?` answers `nil` when the value was already there). Unknown types are never dropped silently. The handlers receive the `WebhookEvent` row, because the row is all we keep.

### src/app/models/milestone.rb
<!-- sha: 4d5ffc3fc02a -->

The model for the `milestones` table: one row each time the subscriber total passes a threshold such as 100, 1,000 or 1,337. A model is a Ruby class that Active Record ties to one table.

```ruby
# A subscriber total that crossed one of the manifest thresholds (AS section 4, CON-days-since-003 section 2.4).
# created_at is the milestone's time (when we recorded it); tagged_at is when Kit said the tag was applied, and stays
# nil until then. The unique index on (kit_connection_id, threshold) is what makes a repeated event a no-op. There is no
# belongs_to: the connection lives in another SQLite file. A model never names a service (spec/architecture/boundaries_spec.rb),
# so who writes rows is told in app/services/milestones/detector.rb and app/jobs/tag_milestone_job.rb, not here.
```

A comment block. Two facts matter. `created_at` is when we recorded the milestone, and `tagged_at` is when Kit said the tag was applied, so `nil` there means not tagged yet. And there is no `belongs_to :kit_connection`, because the connection lives in a different SQLite file and Rails cannot join across files. The boundary spec also forbids a model naming a service, so the comment points at the files that write the rows.

```ruby
class Milestone < ApplicationRecord
```

`class Milestone < ApplicationRecord` gives us `Milestone.create!`, `Milestone.where` and the rest for free. The table name `milestones` is worked out from the class name.

```ruby
  validates :threshold, numericality: { only_integer: true, greater_than: 0 }
```

`validates :threshold, numericality: { only_integer: true, greater_than: 0 }` refuses a row whose threshold is not a whole number above zero. Validations run on `save` and `create!`, but not on `insert_all`, which skips them for speed. The detector uses `insert_all`, but the threshold comes from the manifest, never from outside.

```ruby
  validates :kit_connection_id, :kit_subscriber_id, presence: true
```

`validates :kit_connection_id, :kit_subscriber_id, presence: true` lists two columns in one call. Both must be present. The database says `null: false` as well, so the rule is enforced twice.

```ruby
  scope :untagged, -> { where(tagged_at: nil) }
```

`scope :untagged, -> { where(tagged_at: nil) }` defines `Milestone.untagged`. A scope is a named query. The `->` is a lambda (a small anonymous function) that Rails calls when the scope is used. `where(tagged_at: nil)` turns into `WHERE tagged_at IS NULL`, and it can be chained, for example `Milestone.untagged.where(...)`.

```ruby
end
```

The `end` closes the class.

### src/app/models/webhook_event.rb
<!-- sha: 86c6c334873e -->

The model for the `webhook_events` table: one row per Kit event we have received. A model is a class that stands for a table. See [Active Record](../02-rails.md).

```ruby
class WebhookEvent < ApplicationRecord
  validates :kit_event_id, :event_type, presence: true
end
```

`< ApplicationRecord` gives it the database methods (`create!`, `where`, `count`). `validates ... presence: true` refuses to save a row without those two fields. The unique index on `kit_event_id` (in the migration) is the real guard against duplicates, because the database enforces it even under two requests at once. The model holds no email, name or payload. Models never name services, so the comment points to where rows are written.

### src/app/services/canary/round_trip.rb
<!-- sha: ca9bc7104303 -->

A stub. The canary slices will fill in `Canary::RoundTrip.observe(event)`, which marks a pending round-trip check as seen when the subscriber id matches. Today the method has an empty body, so calling it does nothing and makes no Kit call. A `module` with `def self.observe` is a Ruby namespace with a function in it, like a static method. The folder `app/services/` is an autoload root, so `app/services/canary/round_trip.rb` defines `Canary::RoundTrip`.

### src/app/services/milestones/detector.rb
<!-- sha: 0306348030fb -->

The real milestone detector. Each `subscriber.created` webhook event calls it. It asks Kit for the subscriber total and records a milestone row for every threshold the total has reached, then queues the tagging job.

```ruby
module Milestones
```

`module Milestones` is the namespace, shared with `Tagger`.

```ruby
  # CON-days-since-003 section 2.4, the real thing. For a subscriber.created event it reads Kit's subscriber total and
  # records a Milestone for every manifest threshold m with baseline < m <= total, once each (I-10, QA-04). Only the
  # insert that wins the unique index queues TagMilestoneJob, so two events at the same moment tag once.
  #
  # The order matters. The thresholds still pending are worked out before any Kit call, so once every milestone is
  # recorded an event costs nothing. A burst (one read that passes several thresholds) gives one row per threshold, all
  # carrying this event's subscriber. Kit errors are raised as they are and nothing is written, so ProcessDeliveryJob
  # can retry the event. event is the WebhookEvent row (ids only). client is for specs; the default is the stored token.
```

A comment block. Three rules matter. A milestone is a threshold above the connection's baseline (a list that started at 100 never earns 100). Only the insert that wins the unique index queues a job, so two events at once tag once. And the work is ordered so that, once every milestone is recorded, an event costs no Kit call at all.

```ruby
  module Detector
```

`module Detector` is a bag of functions again.

```ruby
    # The delayed correctness run is queued a little after the 10 minutes in which a milestone may stay untagged.
    CHECK_DELAY = 11.minutes
```

`CHECK_DELAY = 11.minutes` is a constant. `11.minutes` is an Active Support helper that makes a duration, and Rails turns it into seconds when it schedules a job. The correctness check runs 11 minutes later because a milestone may stay untagged for 10 minutes before it counts as late.

```ruby
    def self.call(event, client: nil)
```

`def self.call(event, client: nil)` takes the webhook event row and an optional client. Specs hand in a fake client. The default `nil` means "use the real one".

```ruby
      connection = KitConnection.current or raise Kit::NotConnected, "no Kit connection has been stored yet"
```

`KitConnection.current or raise Kit::NotConnected, "..."` takes the stored connection. `or` is a low-precedence `||`: when the left side is `nil` the right side runs, and `raise` stops the method. With no connection there is nothing to compare against, so it is an error, which the caller (`ProcessDeliveryJob`) will not retry.

```ruby
      pending = pending_thresholds(connection)
      return if pending.empty?
```

`pending = pending_thresholds(connection)` works out which thresholds still need a row before any Kit call is made. `return if pending.empty?` ends the method with no Kit call and no token use when there is nothing to do.

```ruby
      return skip_without_subscriber(event) if event.subscriber_id.nil?
```

`return skip_without_subscriber(event) if event.subscriber_id.nil?` handles an event that came without a subscriber id. With nobody to tag, it logs one line and returns.

```ruby
      client ||= Kit::Client.new(access_token: Kit::TokenManager.fresh_token)
```

`client ||= Kit::Client.new(access_token: Kit::TokenManager.fresh_token)` is Ruby's "assign if empty": it builds the real client only when none was passed in. The token is asked for only now, after the checks above, so an idle event never touches it.

```ruby
      total = client.subscriber_total
      record(connection, pending.select { |threshold| threshold <= total }, event.subscriber_id)
```

`client.subscriber_total` is one Kit read that returns the count of all subscribers. `pending.select { |threshold| threshold <= total }` keeps the thresholds the total has reached, and `record` writes them. If Kit failed, the error simply escapes: nothing has been written, so the whole event can be retried.

```ruby
    end
```

`end` closes `call`.

```ruby
    # Thresholds above the baseline (a baseline of 100 never earns 100, I-10) that have no row yet.
```

A comment for the next method: thresholds above the baseline that have no row yet.

```ruby
    def self.pending_thresholds(connection)
      done = Milestone.where(kit_connection_id: connection.id).pluck(:threshold)
      Canary::Manifest.milestones.select { |threshold| threshold > connection.baseline_total && !done.include?(threshold) }.sort
```

`pending_thresholds` gets the thresholds already stored for this connection with `pluck(:threshold)`, which returns a plain array of numbers without building model objects. Then `Canary::Manifest.milestones.select { ... }` keeps those above the baseline and not in the stored list, and `.sort` makes the order smallest first.

```ruby
    end
    private_class_method :pending_thresholds
```

`end` closes the method, and `private_class_method` hides it from callers outside the module.

```ruby
    # One INSERT per call, no wrapping transaction: the statement is the guard. Rows that lost the race to another event
    # come back missing from the result, and get no job. The jobs are queued after the insert has committed.
```

A comment block. It explains the safety of one `INSERT` with no wrapping transaction. The statement itself is the guard, and a row that lost the race to another event is absent from what comes back, so it gets no job.

```ruby
    def self.record(connection, thresholds, subscriber_id)
      return if thresholds.empty?
```

`def self.record` returns early if the list is empty.

```ruby
      # Rails 7 and later set created_at and updated_at in insert_all by default. The times are given here anyway, so the row
      # carries the one Time.current of this call (the correctness check reads created_at).
      now = Time.current
```

A comment and `now = Time.current`. Rails 7 and later fill `created_at` and `updated_at` in `insert_all` on their own, so the values are not strictly needed. They are given here anyway, so every row of one call carries the same time, taken from `Time.current`. The correctness check reads `created_at`, so it has to be right. (An earlier version of this comment said `insert_all` skips the timestamps. That was wrong for this Rails.) `Time.current` follows Rails' time zone and the test clock.

```ruby
      rows = thresholds.map do |threshold|
        { kit_connection_id: connection.id, threshold: threshold, kit_subscriber_id: subscriber_id, created_at: now, updated_at: now }
      end
```

`rows = thresholds.map do |threshold| { ... } end` builds one hash per threshold. A `map` block returns its last value, so each hash becomes an element of `rows`. The hash holds the connection id, the threshold, the subscriber of this event and the two times. No email or name is included.

```ruby
      ids = Milestone.insert_all(rows, unique_by: %i[kit_connection_id threshold], returning: %w[id]).rows.flatten
```

`Milestone.insert_all(rows, unique_by: %i[kit_connection_id threshold], returning: %w[id])` sends all rows in one SQL statement. `unique_by:` names the unique index, and a row that would break it is skipped without an error. `returning: %w[id]` asks the database to answer with the ids of the rows it really inserted. `%i[...]` and `%w[...]` are Ruby shorthand for an array of symbols and an array of strings. `.rows.flatten` turns the answer `[[7], [8]]` into `[7, 8]`.

```ruby
      ids.each { |id| TagMilestoneJob.perform_later(id) }
```

`ids.each { |id| TagMilestoneJob.perform_later(id) }` queues one tagging job per row that was really inserted. The loser of a race has an empty `ids`, so it queues nothing. That is the point of the whole design.

```ruby
      return if ids.empty?
```

`return if ids.empty?` skips the delayed check when nothing was recorded.

```ruby
      Canary::Manifest.event_triggered_ids.each { |check_id| RunCheckJob.set(wait: CHECK_DELAY).perform_later(check_id) }
```

`RunCheckJob.set(wait: CHECK_DELAY).perform_later(check_id)` queues the correctness run to start 11 minutes from now. `set(wait:)` adds options to the job before it is queued. It is done once for each check the manifest says is triggered by events.

```ruby
    end
    private_class_method :record
```

`end` closes `record`; `private_class_method :record` hides it.

```ruby
    # Without a subscriber id there is nobody to tag. The gap shows in milestone_correctness (rule 2). Ids only in the log.
```

A comment: with no subscriber id there is nobody to tag, and the gap will show up in the correctness check. Only ids are logged.

```ruby
    def self.skip_without_subscriber(event)
      Rails.logger.info("milestone: event #{event.kit_event_id} has no subscriber id, nothing recorded")
    end
```

`skip_without_subscriber` logs one line with the Kit event id. `Rails.logger.info` writes to the application log. The text holds no name, email or token.

```ruby
    private_class_method :skip_without_subscriber
  end
end
```

The last lines close the method hiding, the `Detector` module and the `Milestones` namespace.

### src/app/services/milestones/tagger.rb
<!-- sha: 040f117ab24c -->

Finds or creates the milestone tag in Kit and puts one subscriber in it. The background job and the live probe task both call it, so they cannot behave differently.

```ruby
module Milestones
```

`module Milestones` opens a namespace, the same as `Milestones::Detector` next door. `app/services` is an autoload root, so `app/services/milestones/tagger.rb` must define `Milestones::Tagger`.

```ruby
  # Finds or creates the milestone tag in Kit and puts one subscriber in it. It is shared by TagMilestoneJob and the live
  # probe (rake kit:milestone_probe), so both do exactly the same thing. It returns what Kit said, and raises the typed
  # Kit errors untouched: the callers decide what to retry.
  #
  # What Kit does when a tag name already exists is not captured ([A]). So a 2xx from the create is accepted whatever it
  # holds, and a 422 is answered by listing the tags again: a parallel job may have just made it.
```

A comment block. It returns what Kit said and lets the typed Kit errors pass through untouched, because the job and the probe decide what to retry. It also admits one gap: what Kit does when a tag name already exists was never captured, so the code is built not to depend on it (a 2xx is accepted, a 422 is answered with a second list).

```ruby
  module Tagger
```

`module Tagger` is a module used as a bag of functions. There is nothing to keep between calls, so no object is needed.

```ruby
    # The first page of tags (Kit sends up to 500) says there is more and the tag is not on it. Creating the tag now could
    # make a duplicate, so nothing is created. Not retried: waiting does not change it.
    class TagListIncomplete < StandardError; end
```

`class TagListIncomplete < StandardError; end` is our own error. A class that inherits from `StandardError` is an ordinary Ruby error that `rescue` can catch, and the `; end` puts an empty body on one line. It is raised when Kit says there is another page of tags and ours is not on the first page. The comment explains why nothing is created then: it could duplicate a tag we simply did not see.

```ruby
    Tagged = Data.define(:tag_id, :tagged_at)
```

`Tagged = Data.define(:tag_id, :tagged_at)` makes a small read-only value with two fields, which `call` returns. `Data.define` is Ruby 3.2's light record type, a frozen cousin of `Struct`.

```ruby
    def self.call(client:, subscriber_id:)
      tag_id = tag_id_for(client)
      body = client.tag_subscriber(tag_id: tag_id, subscriber_id: subscriber_id)
      Tagged.new(tag_id: tag_id, tagged_at: parse_time(body.dig("subscriber", "tagged_at")))
    end
```

`def self.call(client:, subscriber_id:)` takes two keyword arguments (the colon after the name makes them required and named). It finds the tag id, asks Kit to tag the subscriber, and wraps the result. `body.dig("subscriber", "tagged_at")` walks into nested hashes and gives `nil` instead of raising if a step is missing. `parse_time` turns Kit's text into a time.

```ruby
    def self.tag_id_for(client)
      listing = client.tags
      found = find_tag(listing)
      return found["id"] if found
      raise TagListIncomplete, "the tag list has another page and the milestone tag is not on the first" if listing.dig("pagination", "has_next_page")

      create_tag(client)
    end
    private_class_method :tag_id_for
```

`tag_id_for` lists the tags with `client.tags` and looks for ours with `find_tag`. `return found["id"] if found` returns early when the tag exists. Otherwise, `listing.dig("pagination", "has_next_page")` being true means the list was cut off, so it raises `TagListIncomplete` and creates nothing. Only when the list is complete and the tag is truly absent does it call `create_tag`. `private_class_method :tag_id_for` makes the method callable only inside this module, the module-level version of `private`.

```ruby
    # A 422 from the create means "not accepted". If a second list now has the tag, a parallel job made it: use it.
    # If not, the 422 is real and is raised again.
    def self.create_tag(client)
      client.create_tag(name: Canary::Manifest.milestone_tag).dig("tag", "id")
    rescue Kit::Unprocessable
      found = find_tag(client.tags)
      raise unless found

      found["id"]
    end
    private_class_method :create_tag
```

`create_tag` posts the new tag with the name from the manifest (`Canary::Manifest.milestone_tag`) and takes the id out of Kit's answer. The `rescue Kit::Unprocessable` is a method-level rescue for Kit's 422. A 422 can mean a parallel job made the tag a moment ago, so it lists again. If the tag is there now, its id is used. If not, a bare `raise` throws the same 422 again, because the failure is real.

```ruby
    # Kit's own case rules for tag names are not captured, so the match ignores case and outer spaces, and the lowest id
    # wins when several match. That avoids making a near-duplicate.
    def self.find_tag(listing)
      wanted = Canary::Manifest.milestone_tag
      listing["tags"].select { |tag| tag["name"].strip.casecmp?(wanted) }.min_by { |tag| tag["id"] }
    end
    private_class_method :find_tag
```

`find_tag` picks our tag out of a list. Kit's rules for upper and lower case in tag names were never captured, so the match ignores case and outer spaces: `tag["name"].strip.casecmp?(wanted)` is true when the two strings are equal ignoring case. `min_by { |tag| tag["id"] }` takes the lowest id when several match, so we never invent a near-duplicate.

```ruby
    # Kit's time as UTC. A value that is not an ISO 8601 time becomes now, with one log line naming only this module, so a
    # tagging that worked is never repeated just because of a time format.
    def self.parse_time(value)
      Time.iso8601(value).utc
    rescue ArgumentError, TypeError
      Rails.logger.warn("#{name}: the tagged_at from Kit was not an ISO 8601 time, using the current time")
      Time.current.utc
    end
    private_class_method :parse_time
```

`parse_time` reads Kit's time with `Time.iso8601(value).utc`, a standard-library parser that raises `ArgumentError` for text that is not an ISO 8601 time and `TypeError` for `nil`. The method-level `rescue` catches both and answers with the current time instead, after logging one line that holds only the module name (`name` is the module's own name). The tagging already worked, so repeating it just because of a time format would be worse than a slightly wrong time. Nothing from Kit's body goes into the log.

```ruby
  end
end
```

The two `end`s close the module and the namespace.

### src/app/services/webhooks/ingest.rb
<!-- sha: e8ce66e5fc32 -->

Owns the `webhook_events` table: turns a checked delivery into rows and one job. See [insert_all and unique indexes](../02-rails.md#insert_all-and-unique-indexes).

```ruby
    Result = Data.define(:received, :duplicates)
```

`Data.define` makes a small read-only value class with two fields. It is Ruby's light version of a TypeScript object type or a Python frozen dataclass.

```ruby
    def self.call(delivery)
      events = delivery.fetch("events")
      rows = events.uniq { |event| event["id"] }.map { |event| row_for(event, delivery["delivery_id"]) }
```

`def self.call` is a method on the module itself. `fetch` is like `[]` but raises if the key is missing. `uniq { ... }` removes repeats of an id inside one delivery, keeping the first, so the database never sees the same id twice in one statement.

```ruby
      new_ids = WebhookEvent.transaction(requires_new: true) do
        inserted = WebhookEvent.insert_all(rows, unique_by: :kit_event_id, returning: %w[kit_event_id]).rows.flatten
        to_run = inserted + stale_unprocessed(rows.map { |row| row[:kit_event_id] } - inserted)
        ProcessDeliveryJob.perform_later(to_run) if to_run.any?
        inserted
      end

      Result.new(received: new_ids.size, duplicates: events.size - new_ids.size)
    end
```

One SQL statement inserts every row. The database skips an id it already has (`unique_by`) and, with `returning`, tells us which rows it really inserted. Those are the new ids. The insert and the enqueue sit inside one `transaction` block. If `perform_later` raises (the queue is a separate SQLite file, so it can fail on its own), the exception leaves the block and the rows are rolled back. The request answers 500, and Kit's retry finds no rows and tries again, instead of finding "duplicates" that no job will ever process. `requires_new: true` makes this a real transaction even when the caller already holds one (the specs run inside one). `ProcessDeliveryJob` sets `enqueue_after_transaction_commit = false` so Rails never delays the enqueue until after the commit, where this rollback could not help.

`stale_unprocessed` handles the other failure: a job that was lost. Among the ids we already had, it picks those with `processed_at` still empty and a `created_at` more than 5 minutes ago (`..STALE_AFTER.ago` is a range with no lower end). They are queued again with the new ids, in one job. A younger row is left alone, because its first job may still be waiting. The answer does not change: a repeated id is still a duplicate. The job's `processed_at` guard makes a second run harmless, so at worst a job for one id runs twice.

`duplicates` is every event in the body that was not newly inserted, so `received + duplicates` is always the number of events in the delivery, even when an id repeats inside one body.

```ruby
    def self.row_for(event, delivery_id)
      { kit_event_id: event["id"], delivery_id: delivery_id, event_type: event["type"],
        kit_created_at: parse_time(event["created"]), subscriber_id: event.dig("data", "subscriber", "id") }
    end
```

Picks only the five fields we keep. `dig` walks into nested hashes and answers `nil` if any step is missing, so an event with `data: {}` gets `subscriber_id: nil`. Nothing else from the body is read, which is how the email and name never reach the database. `private_class_method` keeps the helpers private.

```ruby
    def self.parse_time(value)
      Time.iso8601(value)
    rescue ArgumentError
      nil
    end
```

The schema allows any string for `created`. If it is not an ISO 8601 time we store `nil` and still answer 200, as the contract only calls a schema failure malformed.

### src/app/services/webhooks/shapes.rb
<!-- sha: 0dbfeb13fc17 -->

Loads the runtime schemas for the webhook endpoint from `config/contracts/`, the same way `Kit::ResponseShapes` does for Kit's answers. It is not inside `Kit::` because only `app/lib/kit/` may talk to Kit. `DELIVERY` checks an incoming body. `RESPONSE` describes our own answers and is used by the specs. `JSONSchemer.schema(path)` reads a schema file and gives an object with `valid?`. The schema files are byte copies of the contract and are never edited by hand.

### src/app/services/webhooks/signature.rb
<!-- sha: aca565682810 -->

Checks the `X-Kit-Signature` header. It never raises on bad input. See [how a delivery is signed](../03-kit.md#webhooks-how-a-delivery-is-signed-slice-1).

```ruby
    WINDOW_SECONDS = 300
    MAX_BODY_BYTES = 1024 * 1024
    HEADER = /\At=([0-9]{9,11}),v1=([0-9a-f]{64})\z/
```

Constants for the 5 minute window and the 1 MiB limit (SPEC section 5.3), and the header pattern. It is the contract's pattern with `\A` and `\z` instead of `^` and `$`, because in Ruby `^` and `$` match at line breaks, so a trailing newline would slip through. The round brackets capture the number and the hex digits.

```ruby
    def self.verify(header:, raw_body:, now: Time.now.to_i)
      match = HEADER.match(header.to_s)
      return :bad_signature unless match

      return :stale if (now - match[1].to_i).abs > WINDOW_SECONDS
```

`header:` with a colon is a keyword argument, like a named parameter. `now:` has a default, so specs can pass a fake time. `header.to_s` turns `nil` into `""`, which never matches. Order matters: a badly shaped header is `bad_signature` even when its time is old, then the time window (`(now - t).abs` is the distance in either direction), and only then the hash. The signed text uses the digits of `t` exactly as written in the header (`match[1]`), not the number: a `t` with a leading zero, which the pattern allows, would print differently after `to_i` and never verify.

```ruby
      message = "#{match[1]}.#{raw_body}"
      results = secrets.map do |secret|
        expected = OpenSSL::HMAC.hexdigest("SHA256", secret, message)
        ActiveSupport::SecurityUtils.secure_compare(expected, match[2])
      end
      results.any? ? :ok : :bad_signature
```

The signed text is the digits of `t`, a dot and the raw body. For each secret we compute the HMAC-SHA256 as hex and compare it with the header's value with a constant-time compare. We check every secret and only then combine the answers (`any?`), so the time does not depend on which secret matched.

```ruby
    def self.secrets
      [ ENV["KIT_WEBHOOK_SECRET"], ENV["KIT_WEBHOOK_SECRET_PREVIOUS"] ].map { |s| s.to_s.strip.empty? ? nil : s }.compact
    end
```

Reads both secrets when called, not at boot, so specs can set them. A blank or missing secret is dropped (`compact` removes the `nil`s). An empty HMAC key would let anybody forge a delivery, so with no secret set every delivery is refused. The secret is never printed or logged.

Slice 4 change: Slice 4 adds `sign`, which builds the header Kit would send. `SignatureReplay` uses it. It raises on a blank secret, because an empty key can be reproduced by anyone.

### src/app/jobs/run_check_job.rb
<!-- sha: f5c6b582a028 -->

Runs one check from the manifest, saves the result as a `CheckRun` and hands it to `Canary::IncidentRecorder`. Solid Queue starts it on the schedule in `config/recurring.yml`, and `bin/rails canary:run[id]` starts it by hand. A job is a class with a `perform` method that runs outside the web request. See [jobs](../02-rails.md).

```ruby
require "timeout"
```

`require "timeout"` loads Ruby's `Timeout` module, used below as a last-resort stop.

```ruby
# Runs one check from the manifest, stores the CheckRun and lets the recorder open, keep or close the incident
# (CON-days-since-003 section 1.2). Scheduled by Solid Queue from config/recurring.yml, or run by hand with
# bin/rails canary:run[id]. There is no retry_on: a failed run is a result, and the next schedule tick is the retry
# (sprint review, resolution 6).
#
# This is where the rows get written: CheckRun and Incident never name services themselves. The CheckRun is saved
# before the recorder runs, so a recorder failure raises out of the job and still leaves the run on record.
```

The comment says three things. There is no `retry_on`: a failed run is a result, and the next scheduled run is the retry. This job is the place where rows are written. The `CheckRun` is saved before the recorder runs, so even if the recorder raises, the run stays on record.

```ruby
class RunCheckJob < ApplicationJob
  queue_as :default
```

`RunCheckJob < ApplicationJob` is the Rails job base class. `queue_as :default` puts it in the default queue.

```ruby
  # The check keeps its own deadline and stops starting calls in time. This is the backstop above it (resolution 7).
  BACKSTOP_GRACE_S = 5
```

`BACKSTOP_GRACE_S` is five seconds of slack. A check keeps its own deadline and stops starting Kit calls in time. This is only the safety net above it.

```ruby
  def perform(check_id)
    manifest_check = Canary::Manifest.check(check_id)
    started = Time.current
    result = run(manifest_check)
    check_run = CheckRun.create!(
      check_id: check_id, status: result.status, evidence: result.evidence, ran_at: started,
      duration_ms: ((Time.current - started) * 1000).round
    )
    Canary::IncidentRecorder.record(check_run)
    check_run
  end
```

`perform` is the job. It looks the check up in the manifest (an unknown id raises), notes the start time, runs the check, and saves a `CheckRun` with the status, the evidence, when it started and how many milliseconds it took. `create!` with a bang raises if the row is invalid, so a bad row is never silent. Then the recorder decides what to do with the incident. The last line returns the `CheckRun`, so `canary:run` can print it.

```ruby
  private
```

`private` starts the helper methods.

```ruby
  # A check that raises is an error result, never a lost run. Only our own class name is kept, never the message.
  def run(manifest_check)
    Timeout.timeout(manifest_check.timeout_s + BACKSTOP_GRACE_S) do
      manifest_check.check_class.new(timeout_s: manifest_check.timeout_s).call
    end
  rescue Timeout::Error
    error_result("Timeout::Error", "timeout_s" => manifest_check.timeout_s)
  rescue Kit::NotConnected => e
    error_result(e.class.name, "reason" => "not_connected")
  rescue StandardError => e
    error_result(e.class.name)
  end
```

`run` calls the check class from the manifest, wrapped in `Timeout.timeout`. If it takes longer than its own limit plus the grace, Ruby raises `Timeout::Error` inside it. The `rescue` lines turn every way of failing into an error result: a timeout (keeping the limit), a missing Kit connection (`reason: not_connected`), and any other error. For the last two only the class name is kept, never the message, because a message can hold a value we must not store. A `rescue` after a `def` body covers the whole method, and the first matching clause wins.

```ruby
  def error_result(error_class, extra = {})
    Canary::Checks::Base::Result.new(status: "error", evidence: extra.merge("error_class" => error_class))
  end
```

`error_result` builds the same kind of `Result` a check would, with status `error`. `extra.merge(...)` adds the class name to any extra evidence.

```ruby
end
```

`end` closes the class.

### src/app/models/check_run.rb
<!-- sha: dd67dc5072ca -->

One result of one check: the check id, the status (`pass`, `fail` or `error`), how long it took, when it ran and the masked evidence. A model is a Ruby class tied to a database table by Active Record. See [models](../02-rails.md).

```ruby
# One result of one check (AS section 4). It holds the status, the time and masked evidence, never an email or a
# response body. The evidence is masked in before_save, so no way of saving a row can skip it (not even
# save(validate: false)). Models never name services (spec/architecture/boundaries_spec.rb): who writes the rows
# is told in app/jobs/run_check_job.rb, not here.
```

A comment block. A `CheckRun` never holds an email or a response body. The evidence is masked in `before_save`, so no way of saving a row can skip it, not even `save(validate: false)`. Models never name services, so who writes the rows is told in the job.

```ruby
class CheckRun < ApplicationRecord
  STATUSES = %w[pass fail error].freeze
```

`class CheckRun < ApplicationRecord` ties the class to the table `check_runs` (Rails turns the class name into a plural table name). `STATUSES` is the list of allowed words.

```ruby
  validates :check_id, :ran_at, presence: true
  validates :status, inclusion: { in: STATUSES }
```

Two validations. `validates :check_id, :ran_at, presence: true` refuses a row without them. `inclusion: { in: STATUSES }` refuses any other status word.

```ruby
  before_save { self.evidence = Evidence.mask(evidence) }
```

`before_save` runs a block just before every insert or update. `Evidence.mask(evidence)` returns a cleaned copy (emails and secrets hidden) and we put it back. Because it is a callback and not a validation, it also runs when validation is skipped.

```ruby
end
```

`end` closes the class.

### src/app/models/incident.rb
<!-- sha: ac6458a5063b -->

One failure story of one check. There is no state column: an incident is open while `closed_at` is empty. A partial unique index in the database allows one open row per check. See [models](../02-rails.md).

```ruby
# One failure of one check (AS section 4, CON-days-since-003 section 2.1). State is not a column: an incident is
# open while closed_at is null. The partial unique index in the migration allows only one open row per check id.
# Evidence, note and title are masked in before_save, so nothing unmasked can reach the table. Models never
# name services (spec/architecture/boundaries_spec.rb): who writes the rows is told in the recorder and the
# admin controller, not here.
```

A comment block. State is derived, not stored, so it can never disagree with the dates. Title, note and evidence are masked before save, so nothing unmasked reaches the table.

```ruby
class Incident < ApplicationRecord
  CAUSES = %w[kit ours infra pending].freeze
```

The class and the list of allowed causes. `pending` means "closed but nobody has classified it yet".

```ruby
  validates :check_id, :title, :opened_at, :last_failed_at, presence: true
  validates :cause, inclusion: { in: CAUSES }, allow_nil: true
  validate :cause_fits_state
```

Three rules. The id, title and both dates must be present. The cause may be `nil` (`allow_nil: true`) or one of the four words. `validate :cause_fits_state` runs our own rule method, written below.

```ruby
  scope :open_now, -> { where(closed_at: nil) }
```

`scope :open_now` defines `Incident.open_now`, a reusable query: rows where `closed_at` is `NULL`. A scope is a lambda (`-> { ... }`) that Rails runs when called.

```ruby
  before_save do
    self.evidence = Evidence.mask(evidence)
    self.note = Evidence.mask(note)
    self.title = Evidence.mask(title)
  end
```

The `before_save` block masks evidence, note and title. `self.evidence = ...` assigns to the column. `self.` is needed, because without it Ruby would think it is a new local variable.

```ruby
  def state
    closed_at ? "closed" : "open"
  end
```

`state` answers `"closed"` or `"open"` from `closed_at`. `closed_at ? a : b` is true when the time is not `nil`.

```ruby
  # Whole minutes from opened to closed, rounded down, never below 0. Nil while the incident is open.
  def ttf_minutes
    return nil unless closed_at

    [ ((closed_at - opened_at) / 60).floor, 0 ].max
  end
```

`ttf_minutes` is the time to fix in whole minutes. `return nil unless closed_at` is an early exit while open. Subtracting two times gives seconds; `/ 60` makes minutes and `floor` rounds down. `[ a, 0 ].max` builds a two-item array and takes the larger, so a `closed_at` before `opened_at` (a clock that stepped back) gives 0 and never a negative number. The board's schema allows only a non-negative integer here.

```ruby
  private
```

`private` starts the helper below.

```ruby
  # The INCIDENT schema: an open incident has no "pending" cause, a closed one always has a cause.
  def cause_fits_state
    errors.add(:cause, "cannot be pending while the incident is open") if closed_at.nil? && cause == "pending"
    errors.add(:cause, "cannot be empty once the incident is closed") if closed_at && cause.nil?
  end
```

`cause_fits_state` is the rule from the public `INCIDENT` schema: an open incident cannot be `pending`, and a closed one must have a cause. `errors.add(:cause, "...")` records the problem so `valid?` is false and `save` refuses.

```ruby
end
```

`end` closes the class.

### src/app/services/canary/checks/base.rb
<!-- sha: 862c5a2ab84b -->

What every check has in common. `call` returns a `Result` with a `status` (`pass`, `fail` or `error`) and an `evidence` hash. `fail` means the check judged and found a problem. `error` means it could not judge. Subclasses write only `perform`.

```ruby
module Canary
  module Checks
```

The namespace is `Canary::Checks`.

```ruby
    # What every check has in common (CON-days-since-003 section 1.1). A check's #call answers a Result:
    #
    #   status   "pass", "fail" or "error". fail means the check judged and found a problem. error means the
    #            check could not judge (Kit said 429 or 503, a timeout, a missing setting, our own bug).
    #   evidence a Hash of ids, statuses and failing paths. Never an email, a token, a body or an exception
    #            message. When the status is error, evidence["error_class"] names why.
    #
    # Subclasses define #perform. Everything outside Kit is injectable by keyword, so specs never sleep for real:
    # client (default: Canary::KitAccess.client, read only when a check needs it), clock and sleeper.
```

A comment block. Evidence holds ids, statuses and failing paths, never an email, a token, a body or an exception message. Everything outside Kit can be handed in by keyword, so specs never wait for real.

```ruby
    class Base
```

`class Base` is the parent of every check.

```ruby
      Result = Data.define(:status, :evidence)
```

`Result = Data.define(:status, :evidence)` makes a small unchangeable value class with two fields. `Result.new(status: "pass", evidence: {})` builds one.

```ruby
      # Raised by Base#perform itself: a check class that forgot to define perform is recorded as an error, never a pass.
      class NotBuilt < StandardError; end
```

`NotBuilt` is an error class for a check class that has no `perform` of its own. All six checks are real now, so it only guards against a future check that forgot to write `perform`: the run is recorded as an error, never as a pass. `< StandardError` makes it a normal error, and `; end` closes the empty class on the same line.

```ruby
      # The longest one Kit call can take: open timeout plus read timeout. A check stops starting Kit calls
      # when less than this is left of its timeout_s (sprint review, resolution 7).
      KIT_CALL_BUDGET_S = Kit::Client::OPEN_TIMEOUT + Kit::Client::READ_TIMEOUT
```

`KIT_CALL_BUDGET_S` is the longest one Kit call can take: the open timeout plus the read timeout of `Kit::Client`. A check stops starting Kit calls when less than that is left of its own time limit.

```ruby
      # "contract_drift" for Canary::Checks::ContractDrift
      def self.check_id
        name.demodulize.underscore
      end
```

`self.check_id` turns the class name into the manifest id: `Canary::Checks::ContractDrift` becomes `"contract_drift"` (`demodulize` drops the namespace, `underscore` makes snake_case).

```ruby
      def initialize(client: nil, clock: -> { Time.current }, sleeper: ->(seconds) { sleep(seconds) }, timeout_s: nil)
        @client = client
        @clock = clock
        @sleeper = sleeper
        @timeout_s = timeout_s
      end
```

`initialize` takes keyword arguments with defaults: a client (default none, read only when needed), a clock, a sleeper and a time limit. The clock and sleeper are lambdas (`-> { ... }`), so a spec can move time by hand. The method stores them in instance variables.

```ruby
      def call
        @started_at = clock.call
        perform
      end
```

`call` notes the start time and runs `perform`. Callers use `call`, subclasses write `perform`.

```ruby
      def perform
        raise NotBuilt, "#{self.class.name} does not define perform"
      end
```

The default `perform` raises `NotBuilt`. Checks that exist override it.

```ruby
      private
```

`private` starts the helpers.

```ruby
      attr_reader :clock, :sleeper
```

`attr_reader :clock, :sleeper` makes two small getter methods.

```ruby
      def kit_client
        @client || Canary::KitAccess.client
      end
```

`kit_client` is the injected client, or the one from `KitAccess` when none was given (`a || b`).

```ruby
      def timeout_s
        @timeout_s || Canary::Manifest.check(self.class.check_id).timeout_s
      end
```

`timeout_s` is the injected limit or the manifest's limit for this check.

```ruby
      def elapsed_s
        clock.call - @started_at
      end
```

`elapsed_s` is how many seconds have passed since `call` began.

```ruby
      # True when a call that may take up to needed_s still fits inside this check's timeout_s.
      def time_for?(needed_s = KIT_CALL_BUDGET_S)
        timeout_s - elapsed_s >= needed_s
      end
```

`time_for?` says whether a step that may take up to `needed_s` seconds still fits inside the time limit.

```ruby
      def pass(evidence = {}) = Result.new(status: "pass", evidence: evidence)
      def fail_with(evidence) = Result.new(status: "fail", evidence: evidence)
```

Three tiny builders for results: `pass`, `fail_with` and `error_with` (which also adds the error class name to the evidence).

```ruby
      def error_with(error_class, evidence = {})
        Result.new(status: "error", evidence: evidence.merge("error_class" => error_class))
      end
```

`error_with` merges `"error_class"` into the evidence hash so an error always says why.

```ruby
      # What we keep about a Kit failure: the status, our own class name and a short reason, plus the failing JSON
      # paths when the answer had the wrong shape. Never the message (Kit's wording can carry values) and never a
      # header or body.
      def kit_failure(error)
```

A comment about `kit_failure`: we keep the status, our own class name and a short reason, plus the failing JSON paths when the answer had the wrong shape. Never Kit's message (its wording can carry values) and never a header or body.

```ruby
        reason = if error.is_a?(Kit::RateLimited) then "rate_limited"
        elsif error.is_a?(Kit::Unavailable) && error.status.nil? then error.kind == :timeout ? "timeout" : "no_answer"
        elsif error.is_a?(Kit::Unavailable) then "unavailable"
        elsif error.is_a?(Kit::ShapeDrift) then "shape_drift"
        elsif error.is_a?(Kit::Unauthorized) then "unauthorized"
        elsif error.is_a?(Kit::NotConnected) then "not_connected"
        elsif error.is_a?(Kit::ConnectionLost) then "connection_lost"
        else "unexpected_status"
        end
```

`kit_failure` picks a reason word from the kind of error. A timeout or a refused connection has no HTTP status, so the error's `kind` (decided from the exception class in `Kit::Client`, never from text) gives `timeout` or `no_answer`. A shape change gives `shape_drift`. Slice 3 adds `connection_lost` for `Kit::ConnectionLost`, so an error from a lost login is named instead of falling to `unexpected_status`. `if / elsif / else` as the right-hand side of `reason =` gives the value of the branch that ran.

```ruby
        evidence = { "http_status" => error.status, "error_class" => error.class.name, "reason" => reason }
        evidence["paths"] = error.paths if error.is_a?(Kit::ShapeDrift)
        evidence
```

The evidence has the status, the class name and the reason. For a shape change it also holds the failing paths (`error.paths`), so the incident says which field changed.

```ruby
      end
    end
  end
end
```

The `end`s close the method, class and both modules.

### src/app/services/canary/checks/contract_drift.rb
<!-- sha: bf44f82a8667 -->

Calls the five Kit GET endpoints once each and compares every answer with its schema. A missing or retyped field is drift and the check fails, naming the endpoint, the HTTP status and the JSON path. A new field is not drift. See the [Kit chapter](../03-kit.md).

```ruby
require "timeout"
```

`require "timeout"` for the backstop used below.

```ruby
module Canary
  module Checks
```

The namespace `Canary::Checks`.

```ruby
    # Calls the five Kit GET endpoints once each and compares every answer with its schema (CON-days-since-003
    # section 1.1, I-05). A schema is a lower bound, so a new field is not drift; a missing or retyped one is.
    #
    # Status (sprint review, resolution 6): fail if any endpoint drifted, else error if any call failed or was
    # not reached, else pass. Drift beats error. No retries: one call per endpoint per run. Evidence keeps ids,
    # statuses and JSON paths only, never a value.
```

A comment block with the status rule (sprint review, resolution 6): fail if any endpoint drifted, else error if any call failed or was not reached, else pass. Drift beats error. No retries. Evidence keeps ids, statuses and paths, never a value.

```ruby
    class ContractDrift < Base
```

`class ContractDrift < Base`.

```ruby
      # The call for each GET endpoint id in the manifest. The manifest refuses a GET endpoint with no entry here.
      CALLS = {
        "kit.account.get" => ->(client) { client.account },
        "kit.subscribers.list" => ->(client) { client.subscribers },
        "kit.subscribers.list_total" => ->(client) { client.subscriber_total },
        "kit.tags.list" => ->(client) { client.tags },
        "kit.webhook_endpoints.list" => ->(client) { client.webhook_endpoints }
      }.freeze
```

`CALLS` maps each endpoint id to a lambda that makes the call on a client. The manifest refuses a GET endpoint with no entry here, so the two cannot drift apart.

```ruby
      def perform
        endpoints = CALLS.map do |id, call|
          time_for? ? probe(id, call) : { "id" => id, "result" => "not_checked", "reason" => "time budget" }
        end
        Result.new(status: status_for(endpoints), evidence: evidence_for(endpoints))
      end
```

`perform` goes through the calls. If there is time left (`time_for?`) it probes the endpoint, otherwise it records `not_checked` with the reason `time budget`. The result is built from the list.

```ruby
      private
```

`private` starts the helpers.

```ruby
      def probe(id, call)
        # Timeout is a backstop only. the client's own open and read timeouts end a call first.
        Timeout.timeout(KIT_CALL_BUDGET_S + 2) { call.call(kit_client) }
        { "id" => id, "result" => "pass", "http_status" => 200, "paths" => [] }
      rescue Kit::ShapeDrift => e
        { "id" => id, "result" => "drift", "http_status" => e.status || 200, "paths" => e.paths }
      rescue Kit::Error => e
        { "id" => id, "result" => "error" }.merge(kit_failure(e))
      rescue Timeout::Error
        { "id" => id, "result" => "error", "http_status" => nil, "error_class" => "Timeout::Error", "reason" => "timeout" }
      end
```

`probe` makes one call. `Timeout.timeout` is only a backstop: the client's own open and read timeouts end a call first. A good call gives `pass`. A `Kit::ShapeDrift` gives `drift` with the failing JSON paths. Another Kit error gives `error` plus what `kit_failure` keeps. A `Timeout::Error` gives `error` with reason `timeout`. The order of the `rescue` lines matters: Ruby uses the first one that fits, and `ShapeDrift` is a kind of `Kit::Error`, so it must come first.

```ruby
      def status_for(endpoints)
        results = endpoints.map { |e| e["result"] }
        return "fail" if results.include?("drift")

        (results & %w[error not_checked]).any? ? "error" : "pass"
      end
```

`status_for` maps the list of results to one status. Any drift is `fail`. Otherwise any `error` or `not_checked` is `error`. `(a & b).any?` asks whether the two lists share an item.

```ruby
      def evidence_for(endpoints)
        evidence = { "endpoints" => endpoints }
        failed = endpoints.find { |e| e["result"] == "error" }
        evidence["error_class"] = failed["error_class"] if failed && status_for(endpoints) == "error"
        evidence["error_class"] ||= "TimeBudget" if status_for(endpoints) == "error"
        evidence
      end
```

`evidence_for` keeps the list, and when the status is `error` it names the class of the first failed call (or `TimeBudget` when nothing failed but some were not reached).

```ruby
    end
  end
end
```

The `end`s close the class and the modules.

### src/app/services/canary/checks/milestone_correctness.rb
<!-- sha: 6a31a71ef66d -->

The check that the milestone feature worked. It runs once a day and again 11 minutes after each recorded milestone. It makes at most one Kit call and fails when a milestone has no tag after 10 minutes or when Kit's total passed a threshold that nobody recorded.

```ruby
module Canary
  module Checks
```

Two nested modules: `Canary::Checks`.

```ruby
    # CON-days-since-003 section 1.1 (row milestone_correctness). It runs daily and, after each recorded milestone,
    # 11 minutes later. Two rules:
    #
    #   rule 1 (no Kit call)  a Milestone of this connection with no tagged_at and created more than 10 minutes ago is a fail
    #   rule 2 (one Kit call) a manifest threshold m with baseline < m <= Kit's subscriber total and no Milestone row is a fail
    #
    # A fail beats an error: if rule 1 failed and the Kit call then fails, the result is still the fail. A Kit problem
    # with rule 1 clean means the check could not judge, so it is an error (a 401 too: token_health owns that signal).
    # The evidence holds thresholds, whole numbers and ages only: no subscriber id, no email, no Kit wording.
```

A comment block with the two rules. Rule 1 needs no Kit call: a row of this connection with no `tagged_at` that was created more than 10 minutes ago is a fail. Rule 2 needs one call: a manifest threshold that the Kit total has passed (above the baseline) with no row is a fail. A fail beats an error. If rule 1 failed and the Kit read then failed, the answer is still the fail. If rule 1 is clean and Kit failed, the check could not judge, so it is an error (even a 401, because `token_health` owns that signal). The evidence holds thresholds, whole numbers and ages only.

```ruby
    class MilestoneCorrectness < Base
      OVERDUE_AFTER = 10.minutes
```

`class MilestoneCorrectness < Base` and the constant `OVERDUE_AFTER = 10.minutes`, a duration Active Support makes from the number.

```ruby
      def perform
        state = Canary::KitAccess.connection_state
        return error_with("Kit::NotConnected", "reason" => "not_connected") unless state
```

`perform` reads `connection_state` and answers an error with the reason `not_connected` when there is none.

```ruby
        overdue = overdue_rows(state[:id])
```

`overdue = overdue_rows(state[:id])` runs rule 1 first. `state[:id]` is the connection's id, which `KitAccess` now includes so that a milestone row can be matched to its connection.

```ruby
        evidence = { "baseline_total" => state[:baseline_total], "overdue" => overdue, "missing" => [] }
```

`evidence` is the hash that every outcome shares: the baseline, the overdue list and an empty `missing` list that rule 2 fills in later.

```ruby
        total = read_total
```

`total = read_total` makes the one Kit call. `read_total` returns either the number or the error that stopped it.

```ruby
        return kit_trouble(total, overdue, evidence) if total.is_a?(Kit::Error)
```

`return kit_trouble(...) if total.is_a?(Kit::Error)` handles that error case. `is_a?` asks whether an object is an instance of a class. The answer is a value here, not a raised error, so rule 1's result is not lost.

```ruby
        evidence.merge!("total_count" => total, "missing" => missing_thresholds(state, total))
```

`evidence.merge!(...)` changes the hash in place (the bang `!` marks a method that mutates its receiver) by adding the total and the missing thresholds.

```ruby
        overdue.empty? && evidence["missing"].empty? ? pass(evidence) : fail_with(evidence)
```

`overdue.empty? && evidence["missing"].empty? ? pass(evidence) : fail_with(evidence)` picks a pass only when both rules are clean.

```ruby
      end
```

`end` closes `perform`.

```ruby
      private
```

`private` for the helper methods.

```ruby
      # The total, or the Kit error that stopped us reading it (returned, so the caller can let rule 1 win).
      def read_total
```

`read_total` returns `kit_client.subscriber_total` (the Kit call, one read of the subscribers list with a count) or, in its method-level `rescue Kit::Error => e`, returns the error object itself. Returning an exception instead of raising it lets the caller choose, which is the trick that makes "a fail beats an error" work.

```ruby
        kit_client.subscriber_total
      rescue Kit::Error => e
        e
      end
```

The `rescue` branch and the `end` of `read_total`: the error `e` is the return value.

```ruby
      # Rule 1 already failed: keep the fail and note that rule 2 could not be read. Otherwise nothing can be judged.
      def kit_trouble(error, overdue, evidence)
        return error_with(error.class.name, kit_failure(error)) if overdue.empty?

        fail_with(evidence.merge("rule_2_error" => kit_failure(error)["reason"]))
      end
```

`kit_trouble` decides what a Kit error means. If rule 1 already found overdue rows, the result is still a fail, now with a `rule_2_error` note holding only a short fixed reason from `kit_failure`. Otherwise the check cannot judge, and `error_with` records the error class name and the reason.

```ruby
      def overdue_rows(connection_id)
        now = clock.call
        Milestone.untagged.where(kit_connection_id: connection_id).where(created_at: ...(now - OVERDUE_AFTER)).order(:threshold).map do |row|
          { "threshold" => row.threshold, "age_minutes" => ((now - row.created_at) / 60).floor }
        end
      end
```

`overdue_rows(connection_id)` is rule 1. `clock.call` is the check's clock (fixed in specs). `Milestone.untagged.where(kit_connection_id: connection_id)` uses the scope from the model. `where(created_at: ...(now - OVERDUE_AFTER))` uses a beginless range, `...x` means "everything before x", and Rails turns it into `created_at < x`. `.order(:threshold)` gives the smallest first, and `map` builds one hash per row with the threshold and the age in whole minutes (`(now - row.created_at) / 60` is seconds divided by 60, and `.floor` drops the fraction). No subscriber id is in it.

```ruby
      def missing_thresholds(state, total)
        recorded = Milestone.where(kit_connection_id: state[:id]).pluck(:threshold)
        Canary::Manifest.milestones.select { |m| state[:baseline_total] < m && m <= total && !recorded.include?(m) }.sort
      end
```

`missing_thresholds` is rule 2. `recorded` is the thresholds already stored for this connection. Then `Canary::Manifest.milestones.select { ... }` keeps those where the baseline is below the threshold and the threshold is at most the Kit total and no row exists, and `.sort` makes them ascending. The test mirrors the detector's own rule, so a healthy system finds nothing.

```ruby
    end
  end
end
```

The `end`s close the class and the two modules.

### src/app/services/canary/checks/token_health.rb
<!-- sha: 5bcde3c7afc0 -->

The hourly check that Kit still accepts our stored login. It asks the token manager for a fresh token, calls Kit's account endpoint with it and judges the answer. It also watches one Kit behaviour that we rely on, whether Kit accepts a refresh token a second time.

```ruby
module Canary
  module Checks
```

Two nested modules: `Canary::Checks`, the folder `app/services/canary/checks/`.

```ruby
    # CON-days-since-003 section 1.1 (row token_health), CON-days-since-001 section 1.2 and section 7. Once an hour it asks
    # the token manager for a fresh token and calls GET /v4/account with it. It never forces a refresh: fresh_token
    # refreshes by itself when fewer than 24 hours are left, and that is the only refresh this check can cause.
    #
    #   pass  the account answered 200 and Kit's refresh token rule (reuse accepted or refused) is unchanged
    #   fail  the stored login is dead (invalid_grant or a lost connection), Kit refused the access token (401, at the
    #         refresh or at the account call), or the reuse rule changed since the last time we looked
    #   error the check could not judge: Kit said 429 or 5xx, did not answer, sent a different shape, or no connection
    #         exists yet
    #
    # The evidence holds ids, statuses, times and booleans only. Never a token, the account name or any Kit wording.
```

A comment block with the verdicts. `pass` means the account answered 200 and the reuse rule did not change. `fail` means the login is dead, Kit refused the access token with 401, or the reuse rule flipped. `error` means the check could not judge (Kit said 429 or 5xx, did not answer, sent a different shape, or there is no connection yet). It never forces a refresh: `fresh_token` refreshes by itself when fewer than 24 hours are left, and that is the only refresh this check can cause. The evidence is ids, statuses, times and booleans only.

```ruby
    class TokenHealth < Base
```

`class TokenHealth < Base` makes a check. `Base` supplies `pass`, `fail_with`, `error_with`, the clock and the time budget.

```ruby
      def initialize(token_source: Kit::TokenManager, **options)
        super(**options)
        @token_source = token_source
      end
```

`def initialize(token_source: Kit::TokenManager, **options)` takes a keyword with a default. Specs pass a fake token source. `super(**options)` hands every other keyword (the clock, the client, the time budget) up to `Base#initialize`; `**` collects and spreads a hash of keywords. `@token_source = token_source` keeps it in an instance variable, a value that belongs to this object.

```ruby
      def perform
        before = Canary::KitAccess.connection_state
        return error_with("Kit::NotConnected", "reason" => "not_connected") unless before
```

`perform` starts by reading `Canary::KitAccess.connection_state`, the five safe facts about the connection (never a token). `return error_with(...) unless before` ends the check as an error when there is no connection, with the class name `Kit::NotConnected` and a plain reason.

```ruby
        @step = "refresh"
```

`@step = "refresh"` records which stage the check has reached. If something fails, the evidence says whether it was the refresh or the account call, which are different faults.

```ruby
        @last_known = last_recorded_flag(before)
```

`@last_known = last_recorded_flag(before)` reads the reuse flag from the previous run, described below, before this run can change it.

```ruby
        token = @token_source.fresh_token
```

`token = @token_source.fresh_token` is the only line that can cause a refresh. It returns a valid access token, and the stored connection may have changed underneath it.

```ruby
        return error_with("TimeBudget", facts(before, before)) unless time_for?
```

`return error_with("TimeBudget", ...) unless time_for?` ends the check as an error if the refresh took so long that the account call would not fit in the time the check is allowed. `time_for?` comes from `Base`.

```ruby
        @step = "account"
```

`@step = "account"` moves the marker on, so a failure from here on is reported as an account failure.

```ruby
        client = @client || Canary::KitAccess.client_for(token)
        account = client.account
```

`client = @client || Canary::KitAccess.client_for(token)` uses a client the spec injected, or builds a real one from the token. Going through `KitAccess` keeps the Kit client class out of this file, which the boundary spec requires. `client.account` is the call to `GET /v4/account`.

```ruby
        judge(before, client.last_status, account)
```

`judge(before, client.last_status, account)` compares the answers and returns the result. `client.last_status` is the HTTP status of the last call, which is stored as `http_status` in the evidence.

```ruby
      rescue Kit::InvalidGrant, Kit::ConnectionLost
        fail_with(facts(before, Canary::KitAccess.connection_state || before))
```

`rescue Kit::InvalidGrant, Kit::ConnectionLost` catches the two errors that mean the stored login is dead. It answers `fail_with(facts(...))` with the connection's state as it is now (the refresh may have marked it `lost`). `||` falls back to the earlier state if the row disappeared.

```ruby
      rescue Kit::Unauthorized => e
        fail_with(facts(before, Canary::KitAccess.connection_state || before, http_status: e.status))
```

`rescue Kit::Unauthorized => e` means Kit refused the access token with HTTP 401. It is a fail, and `e.status` (401) goes into the evidence as `http_status`.

```ruby
      rescue Kit::Error => e
        error_with(e.class.name, kit_failure(e).merge("step" => @step))
```

`rescue Kit::Error => e` catches every other Kit error (429, 5xx, timeout, a different shape). They are errors, not fails: the check could not judge. `kit_failure(e)` from `Base` gives a fixed reason with no Kit text, and `merge("step" => @step)` adds the stage.

```ruby
      end
```

`end` closes `perform`. The method-level `rescue` clauses above belong to it.

```ruby
      private
```

`private` makes every method below it callable only from inside the class.

```ruby
      def judge(before, http_status, account)
        after = Canary::KitAccess.connection_state || before
        evidence = facts(before, after, http_status: http_status, on_trial: account.dig("account", "plan", "on_trial"))
        changed = !@last_known.nil? && !after[:refresh_reuse_accepted].nil? && @last_known != after[:refresh_reuse_accepted]
        changed ? fail_with(evidence) : pass(evidence)
      end
```

`judge` takes the connection state again with `connection_state || before`. It builds the evidence and decides whether the reuse flag changed. `changed` is true only when the last known value is not `nil`, the new one is not `nil` and the two differ. Both `nil` checks matter: a flag nobody has measured yet is not a change. `changed ? fail_with(evidence) : pass(evidence)` is a ternary that picks the verdict.

```ruby
      # The eight facts, always the same keys. refresh_reuse_accepted_before is the value last recorded, not only this
      # run's own starting value: a refresh by another caller (the milestone detector asks for a fresh token too) can
      # flip the flag between two hourly runs.
```

A comment on the evidence. The flag shown as "before" is the last recorded one, not only this run's starting value, because another caller (the milestone detector also asks for a fresh token) can flip it between two hourly runs.

```ruby
      def facts(before, after, http_status: nil, on_trial: nil)
        {
          "http_status" => http_status, "step" => @step, "status" => after[:status], "expires_at" => after[:expires_at].utc.iso8601,
          "refreshed" => after[:expires_at] > before[:expires_at], "refresh_reuse_accepted_before" => @last_known,
          "refresh_reuse_accepted_after" => after[:refresh_reuse_accepted], "on_trial" => on_trial
        }
      end
```

`facts` always returns the same eight keys, so the board can rely on them. `"http_status"` and `"on_trial"` are `nil` when unknown. `"expires_at"` is written in UTC as an ISO 8601 string, and `"refreshed"` is true when the expiry moved forward during this run. The reuse flag is shown twice, as it was last recorded and as it is now. The `http_status: nil, on_trial: nil` in the signature are optional keywords with defaults.

```ruby
      # The flag as the newest finished run saw it (a run that ended in error says nothing), else the stored value now.
      def last_recorded_flag(before)
        previous = CheckRun.where(check_id: "token_health").where.not(status: "error").order(ran_at: :desc, id: :desc).first
        value = previous&.evidence&.dig("refresh_reuse_accepted_after")
        [ true, false ].include?(value) ? value : before[:refresh_reuse_accepted]
      end
```

`last_recorded_flag` finds the newest earlier `token_health` run that did not end in `error` (an error run says nothing about the flag) with `where(...).where.not(status: "error").order(ran_at: :desc, id: :desc).first`. It reads its stored `refresh_reuse_accepted_after`. `previous&.evidence&.dig(...)` uses the safe-navigation operator `&.`, which gives `nil` instead of an error when there is no earlier run. If the value is a real boolean it is used; otherwise the stored value from this run's own start is the starting point. `[ true, false ].include?(value)` is a way to test "is a boolean" because `nil` is neither.

```ruby
    end
  end
end
```

The `end`s close the method, the class and the two modules.

### src/app/services/canary/checks/rate_budget.rb
<!-- sha: 883c3fe19a58 -->

Reads the counts `Kit::RateCounter` keeps and fails when the busiest minute of the last hour reaches 300 Kit calls (CON-days-since-001 section 7). It makes no Kit call itself.

```ruby
module Canary
  module Checks
```

Two nested modules: `Canary::Checks`.

```ruby
    # The busiest minute of the last hour must stay under 300 Kit calls (CON-days-since-001 section 7, AC-045).
    # It reads the counts Kit::RateCounter keeps and makes no Kit call itself. Where the cache keeps nothing
    # (a NullStore) the count would always be 0, so that is an error, never a pass.
```

A comment block. Where the cache keeps nothing (a `NullStore`), the count would always be 0, which would look like a pass. So that case is an error, never a pass.

```ruby
    class RateBudget < Base
      LIMIT_PER_MINUTE = 300
```

`class RateBudget < Base` is a check. `LIMIT_PER_MINUTE` is the limit from the contract.

```ruby
      def perform
        unless Kit::RateCounter.available?
          return error_with("RateCounterUnavailable", "reason" => "rate counter not available here")
        end
```

`perform` first asks `Kit::RateCounter.available?`. If there is no real cache, it answers an error with the class name `RateCounterUnavailable` and a plain reason. `unless ... end` with a `return` inside is an early exit.

```ruby
        peak = Kit::RateCounter.counts_for_last_hour(now: clock.call).values.max.to_i
        evidence = { "peak_per_minute" => peak }
        peak >= LIMIT_PER_MINUTE ? fail_with(evidence) : pass(evidence)
```

`counts_for_last_hour(now: clock.call)` gives a hash of minute to count. `.values.max.to_i` takes the biggest count (`nil.to_i` is 0 when the hash is empty). The evidence holds just that number. `peak >= LIMIT ? fail_with(...) : pass(...)` answers fail at 300 or more.

```ruby
      end
    end
  end
end
```

The `end`s close the method, class, and both modules.

### src/app/services/canary/checks/signature_replay.rb
<!-- sha: ce9c42073178 -->

Posts four deliveries to our own `/webhooks/kit` and checks each answer: forged must get 401, stale (signed 310 seconds ago) 401, replayed (signed 600 seconds ago) 401, and a fresh correct one 200. It makes no Kit call and uses no token. This is the only file in `app/` that may use `Net::HTTP`.

```ruby
require "net/http"
require "openssl"
```

Two `require` lines: Ruby's own HTTP client and OpenSSL, whose error class is rescued below.

```ruby
module Canary
  module Checks
```

The namespace `Canary::Checks`.

```ruby
    # Posts four deliveries to our own /webhooks/kit and checks each answer (CON-days-since-003 section 1.1,
    # sprint review resolution 9). The body is the real captured Kit delivery (config/canary/subscriber_created.raw.json,
    # a byte copy guarded by a spec):
    #   forged    well-formed header, wrong signature          expect 401
    #   stale     correct signature, t 310 s old               expect 401
    #   replayed  correct signature, t 600 s old               expect 401
    #   fresh     correct signature, now                       expect 200
    # No Kit call and no token. This file is the only one in app/ allowed to use Net::HTTP (boundaries_spec).
    # Evidence lists each probe's status and the "error" code from the JSON answer, never a body.
```

A comment with the four probes in a table, and two rules: no Kit call, and `boundaries_spec` allows `Net::HTTP` in this file only. Evidence lists each probe's status and the `error` code from our own JSON answer, never a body.

```ruby
    class SignatureReplay < Base
```

`class SignatureReplay < Base`.

```ruby
      OPEN_TIMEOUT = 2 # seconds to connect
      READ_TIMEOUT = 5 # seconds to wait for the answer
      PROBE_BUDGET_S = OPEN_TIMEOUT + READ_TIMEOUT
      BODY_PATH = Rails.root.join("config/canary/subscriber_created.raw.json")
      DELIVERY_ID = "19473722".freeze # the id in the capture; the controller only logs it
```

Timeouts and the body. We wait 2 seconds to connect and 5 to get the answer. `BODY_PATH` is the byte copy of the real captured Kit delivery. `DELIVERY_ID` is the id in that capture, which the controller only logs.

```ruby
      PROBES = [
        { name: "forged", age: 0, expect: 401 },
        { name: "stale", age: 310, expect: 401 },
        { name: "replayed", age: 600, expect: 401 },
        { name: "fresh", age: 0, expect: 200 }
      ].freeze
```

`PROBES` lists the four tries with the age of the signature in seconds and the status we expect.

```ruby
      def perform
        base = ENV["PUBLIC_BASE_URL"].to_s.strip
```

`perform` first reads `PUBLIC_BASE_URL`. Missing means this machine cannot judge, so it is an error.

```ruby
        return not_configured("PUBLIC_BASE_URL") if base.empty?

        secret = ENV["KIT_WEBHOOK_SECRET"].to_s.strip
        return not_configured("KIT_WEBHOOK_SECRET") if secret.empty?
```

The same for `KIT_WEBHOOK_SECRET`, the secret Kit signs with and which we use to sign the probes.

```ruby
        uri = URI.join(base.end_with?("/") ? base : "#{base}/", "webhooks/kit")
        body = BODY_PATH.binread
        now = clock.call.to_i
        probes = []
```

It builds the address (`URI.join` adds the path `webhooks/kit`), reads the body as bytes (`binread`), notes the time once, and starts an empty list.

```ruby
        PROBES.each do |probe|
          unless time_for?(PROBE_BUDGET_S)
            probes << { "name" => probe[:name].to_s, "status" => nil, "error" => "time budget" }
            next
          end
          probes << send_probe(uri, body, probe, header_for(probe, body, now, secret))
        end
```

For each probe: if the time left is too short for one more it records a probe with no status and the words `time budget`. Otherwise it sends the probe with the header made by `header_for`.

```ruby
        judge(probes)
      end
```

`judge` turns the list into one result.

```ruby
      private
```

`private` starts the helpers.

```ruby
      def not_configured(setting)
        error_with("NotConfigured", "setting" => setting, "reason" => "not configured here")
      end
```

`not_configured` answers an error that names the missing setting and says "not configured here".

```ruby
      def header_for(probe, body, now, secret)
        t = now - probe[:age]
        return "t=#{t},v1=#{'0' * 64}" if probe[:name] == "forged"

        Webhooks::Signature.sign(body, t: t, secret: secret)
      end
```

`header_for` makes the `X-Kit-Signature` value. The forged probe uses a well-formed header with 64 zeros as the signature. The others use `Webhooks::Signature.sign` with the right time (now minus the age).

```ruby
      # One POST. A connection problem becomes a probe with no status and the exception class, never the message.
      def send_probe(uri, body, probe, signature)
        response = post(uri, body, signature)
        { "name" => probe[:name], "status" => response.code.to_i, "error" => error_code(response.body), "expect" => probe[:expect] }
      rescue SystemCallError, Net::OpenTimeout, Net::ReadTimeout, IOError, OpenSSL::SSL::SSLError, SocketError => e
        { "name" => probe[:name], "status" => nil, "error" => nil, "failed_with" => e.class.name }
      end
```

`send_probe` posts once and keeps the status code and our own `error` word. If the connection fails (a refused connection, a timeout, a TLS error) the probe has no status and only the class name of the exception is kept, never the message. One `rescue` can list many classes.

```ruby
      def post(uri, body, signature)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.open_timeout = OPEN_TIMEOUT
        http.read_timeout = READ_TIMEOUT
        request = Net::HTTP::Post.new(uri.request_uri)
        request["Content-Type"] = "application/json"
        request["User-Agent"] = "Kit-Webhooks/2.0"
        request["X-Kit-Delivery"] = DELIVERY_ID
        request["X-Kit-Signature"] = signature
        request.body = body
        http.request(request)
      end
```

`post` uses Ruby's `Net::HTTP`: a connection to the host and port, TLS when the scheme is `https`, the two timeouts, then a POST with the same headers Kit sends. The body is the raw bytes.

```ruby
      # The "error" word of our own JSON answer ("stale", "bad_signature"). Anything else is dropped.
      def error_code(text)
        code = JSON.parse(text.to_s)["error"]
        code.to_s.match?(/\A[a-z_]{1,30}\z/) ? code : nil
      rescue JSON::ParserError
        nil
      end
```

`error_code` reads the `error` word of our own JSON answer, such as `stale` or `bad_signature`. It is kept only when it is short lower-case letters and underscores, so nothing odd can get in. Bad JSON gives `nil`.

```ruby
      def judge(probes)
        broken = probes.find { |p| p["status"].nil? || p["status"] >= 500 }
        expected = PROBES.to_h { |p| [ p[:name].to_s, p[:expect] ] }
        evidence = { "probes" => probes.map { |p| p.slice("name", "status", "error") } }
        if broken
          evidence["error_class"] = broken["failed_with"] || "UnexpectedStatus"
          return Result.new(status: "error", evidence: evidence)
        end

        wrong = probes.any? { |p| p["status"] != expected.fetch(p["name"]) }
        wrong ? fail_with(evidence) : pass(evidence)
      end
```

`judge` first looks for a broken probe (no answer, or a 5xx). That is an `error`, and its class name (or `UnexpectedStatus`) is the reason. Otherwise any probe whose status is not the expected one makes the check `fail`; all four right makes it `pass`. `p.slice(...)` keeps only the three safe fields in the evidence.

```ruby
    end
  end
end
```

The `end`s close the class and the modules.

### src/app/services/canary/checks/webhook_round_trip.rb
<!-- sha: ec8a9e2de33e -->

Proves the whole inbound path. It reads the Kit webhook endpoint list, creates one canary subscriber in Kit, and waits for our own `WebhookEvent` row to show that Kit sent `subscriber.created` back to us. The email is built from a template, sent once and never kept. See the [Kit chapter](../03-kit.md).

```ruby
module Canary
  module Checks
```

The namespace `Canary::Checks`.

```ruby
    # Proves the whole inbound path (CON-days-since-003 section 1.1, sprint review resolution 8):
    #   1. read the Kit webhook endpoint list and judge endpoint KIT_WEBHOOK_ENDPOINT_ID (active, or fail),
    #   2. refuse to go on when CANARY_EMAIL_TEMPLATE is unset or has no {n} (error, nothing is created),
    #   3. create one canary subscriber in Kit,
    #   4. poll WebhookEvent every 2 s, up to 120 s, for subscriber.created with that subscriber id.
    # A WebhookEvent row is the proof, so this works across processes. The email is built from the template, sent
    # once and never kept: evidence holds ids, statuses and times only.
```

A comment with the four steps and the main idea: a `WebhookEvent` row is the proof, so the check works across processes (the check runs in a worker, the delivery arrives in the web process). Evidence holds ids, statuses and times only.

```ruby
    class WebhookRoundTrip < Base
      WAIT_SECONDS = 120
      POLL_SECONDS = 2
      FIRST_NAME = "Canary".freeze
```

`class WebhookRoundTrip < Base` and three constants: wait up to 120 seconds, poll every 2, and the first name sent to Kit.

```ruby
      def perform
        endpoint_id = ENV["KIT_WEBHOOK_ENDPOINT_ID"].to_s.strip
        return not_configured("KIT_WEBHOOK_ENDPOINT_ID") if endpoint_id.empty?
```

`perform` starts with the endpoint id from `KIT_WEBHOOK_ENDPOINT_ID`. When it is empty the check answers `not_configured`, an error: this machine cannot judge.

```ruby
        evidence = { "endpoint_id" => endpoint_id.to_i }
        listed = kit_client.webhook_endpoints.fetch("webhook_endpoints").find { |e| e["id"] == endpoint_id.to_i }
        return fail_with(evidence.merge("failure" => "endpoint_missing")) unless listed
```

It reads the endpoint list from Kit and finds our endpoint by id. Not listed is a `fail` with the word `endpoint_missing`. `.fetch("webhook_endpoints")` raises if the key is missing, which shows up as a shape problem.

```ruby
        evidence["endpoint_status"] = listed["status"]
        return fail_with(evidence.merge("failure" => "endpoint_not_active")) unless listed["status"] == "active"
```

A listed endpoint that is not `active` is a `fail` with `endpoint_not_active`. The status is kept in the evidence.

```ruby
        template = ENV["CANARY_EMAIL_TEMPLATE"].to_s.strip
        return not_configured("CANARY_EMAIL_TEMPLATE", evidence) unless template.include?("{n}")
        return error_with("TimeBudget", evidence) unless time_for?(KIT_CALL_BUDGET_S + WAIT_SECONDS)
```

The email template from `CANARY_EMAIL_TEMPLATE` must hold `{n}`, where the run puts a number. Without it, nothing is created and the answer is an error. Next, the check refuses to start if the time left is less than one call plus the 120 second wait.

```ruby
        create_and_wait(template, evidence)
```

Everything is fine so far, so it creates the subscriber and waits.

```ruby
      rescue Kit::Error => e
        error_with(e.class.name, (evidence || {}).merge(kit_failure(e).except("error_class")))
      end
```

A `rescue` for any `Kit::Error` at the end of `perform` turns a Kit failure (429, 503, timeout, wrong shape, 401) into an `error` result. `kit_failure(e)` keeps the status, a reason word and, for a wrong shape, the failing JSON paths. Kit's message is never kept. `(evidence || {})` is used because the error may come before `evidence` was set.

```ruby
      private
```

`private` starts the helpers.

```ruby
      def create_and_wait(template, evidence)
        email = template.gsub("{n}", @started_at.to_i.to_s)
        subscriber_id = kit_client.create_subscriber(email: email, first_name: FIRST_NAME).dig("subscriber", "id")
        evidence = evidence.merge("subscriber_id" => subscriber_id)
        waited = wait_for_event(subscriber_id)
        return pass(evidence.merge("wait_seconds" => waited)) if waited

        fail_with(evidence.merge("failure" => "no_event", "wait_seconds" => WAIT_SECONDS))
      rescue Kit::Unprocessable
        fail_with(evidence.merge("failure" => "rejected", "http_status" => 422))
      end
```

`create_and_wait` builds the email from the template and the start time, and asks Kit to create the subscriber. Only the id from the answer is kept (`dig` goes into nested hashes safely). Then it waits. An event seen is a `pass` with how long it took, no event is a `fail`. A `Kit::Unprocessable` (HTTP 422) is a `fail` with the fixed word `rejected` and the status 422. The message is not kept: Kit's wording can echo the email or other values.

```ruby
      # Seconds waited when the event showed up, or nil after WAIT_SECONDS.
      def wait_for_event(subscriber_id)
        waited = 0
        while waited < WAIT_SECONDS
          sleeper.call(POLL_SECONDS)
          waited += POLL_SECONDS
          return waited if event_seen?(subscriber_id)
        end
        nil
      end
```

`wait_for_event` sleeps two seconds, counts the wait, and asks whether the event arrived. `sleeper` is injectable, so specs do not wait for real. It answers the seconds waited, or `nil` after 120.

```ruby
      # Only an event that arrived after this run started counts, so an older canary cannot vouch for this one.
      def event_seen?(subscriber_id)
        WebhookEvent.where(event_type: "subscriber.created", subscriber_id: subscriber_id, created_at: @started_at..).exists?
      end
```

`event_seen?` asks the database for a `subscriber.created` row with that subscriber id created after this run began (`@started_at..` is an open-ended range), so an old canary cannot vouch for this one.

```ruby
      def not_configured(setting, evidence = {})
        error_with("NotConfigured", evidence.merge("setting" => setting, "reason" => "not configured here"))
      end
```

`not_configured` is the shared way to say "this setting is missing here", always an error.

```ruby
    end
  end
end
```

The `end`s close the class and the modules.

### src/app/services/canary/incident_recorder.rb
<!-- sha: 89ef0c40c89b -->

Turns check results into incidents by the table in CON-days-since-003 section 2.1. This module owns the writes to `Incident` (with the admin controller, which sets only the cause and minutes, and `db/seeds.rb`). One call per `CheckRun`.

```ruby
module Canary
```

`module Canary` namespace.

```ruby
  # Turns check results into incidents, following CON-days-since-003 section 2.1 (AS section 4: this module owns
  # writes to Incident; the admin controller only sets cause and human minutes, and db/seeds.rb adds the two
  # DIS-001 entries). One call per CheckRun:
  #
  #   fail or error, nothing open   -> open a new incident (cause empty, evidence and note from this run)
  #   fail or error, one open       -> keep it, move last_failed_at
  #   pass, one open                -> close it at the run's time; an empty cause becomes "pending"
  #   pass, nothing open            -> nothing
  #   any run older than the open incident's last failure -> nothing (see older_than?)
  #
  # A closed incident is never reopened: a later failure opens a new row. The partial unique index
  # (check_id where closed_at is null) is the final guard; if another writer wins the race to open one, the
  # insert fails with RecordNotUnique and we treat it as "an open incident already exists".
```

A comment with the table: a failure with nothing open opens an incident, a failure with one open keeps it and moves `last_failed_at`, a pass with one open closes it (an empty cause becomes `pending`), a pass with nothing open does nothing, and a run older than the open incident's last failure does nothing. A closed incident is never reopened. The partial unique index is the last guard: if another writer opens one first, the insert fails with `RecordNotUnique`.

```ruby
  module IncidentRecorder
```

`module IncidentRecorder` is a bag of functions.

```ruby
    # action is :opened, :kept, :closed or :none. incident is the row touched, or nil for :none.
    Result = Data.define(:action, :incident)
```

`Result` says what happened: `:opened`, `:kept`, `:closed` or `:none`, and the incident touched.

```ruby
    def self.record(check_run)
      Incident.transaction do
        open_incident = Incident.open_now.find_by(check_id: check_run.check_id)
        if open_incident && older_than?(open_incident, check_run)
          Result.new(action: :none, incident: nil)
        elsif check_run.status == "pass"
          close(open_incident, check_run)
        elsif open_incident
          keep(open_incident, check_run)
        else
          open_new(check_run)
        end
      end
    end
```

`record` does everything inside one transaction. SQLite takes the write lock when the transaction begins (`default_transaction_mode: immediate` in `database.yml`), so the lookup and the write cannot interleave with another writer. It looks for an open incident of this check. An old run is ignored, a pass closes, a failure keeps or opens.

```ruby
    # A run that finished before the incident's latest failure (a slow run that was overtaken) is ignored. Acting
    # on it would move last_failed_at backwards or close the incident at a time before it opened, which gives a
    # negative time to fix.
```

A comment: a run that finished before the incident's latest failure (a slow run that was overtaken) is ignored. Acting on it would move `last_failed_at` backwards or close the incident before it opened, giving a negative time to fix.

```ruby
    def self.older_than?(open_incident, check_run)
      check_run.ran_at < [ open_incident.opened_at, open_incident.last_failed_at ].compact.max
    end
    private_class_method :older_than?
```

`older_than?` compares the run time with the later of the two incident times. `.compact.max` drops `nil` and takes the biggest. `private_class_method` keeps it out of the public face of the module.

```ruby
    def self.close(open_incident, check_run)
      return Result.new(action: :none, incident: nil) unless open_incident

      open_incident.update!(closed_at: check_run.ran_at, cause: open_incident.cause || "pending")
      Result.new(action: :closed, incident: open_incident)
    end
    private_class_method :close
```

`close` returns `:none` when nothing is open. Otherwise it sets `closed_at` to the run's time and an empty cause to `pending`. `update!` raises if a rule is broken.

```ruby
    def self.keep(open_incident, check_run)
      open_incident.update!(last_failed_at: check_run.ran_at)
      Result.new(action: :kept, incident: open_incident)
    end
    private_class_method :keep
```

`keep` only moves `last_failed_at`. The evidence and note stay those of the first failure.

```ruby
    def self.open_new(check_run)
      # requires_new makes this a savepoint, so a refused insert does not poison the surrounding transaction.
      incident = Incident.transaction(requires_new: true) do
        Incident.create!(
          check_id: check_run.check_id, title: NoteTemplates.title(check_run), note: NoteTemplates.note(check_run),
          evidence: check_run.evidence, opened_at: check_run.ran_at, last_failed_at: check_run.ran_at
        )
      end
```

`open_new` creates the row inside a savepoint (`requires_new: true`), so a refused insert does not poison the outer transaction. The title and note come from `NoteTemplates`, the evidence from the run.

```ruby
      Result.new(action: :opened, incident: incident)
    rescue ActiveRecord::RecordNotUnique
      # Someone else opened it between our lookup and our insert. Same outcome as finding it open.
      keep(Incident.open_now.find_by!(check_id: check_run.check_id), check_run)
    end
```

`rescue ActiveRecord::RecordNotUnique` handles the race: someone opened it between our lookup and our insert. The result is the same as finding it open, so we `keep` that incident.

```ruby
    private_class_method :open_new
  end
end
```

The `end`s close the module and the namespace.

### src/app/services/canary/kit_access.rb
<!-- sha: 588a4dcaf020 -->

The one place the checks get a Kit client and the connection state. Slice 4 Part A runs before Slice 2 stores a Kit connection, so there is nothing to build a client from yet. Slice 2 changes only this file.

```ruby
module Canary
```

`module Canary` opens the namespace for everything the canary does.

```ruby
  # The one place the checks get a Kit client and the connection state (sprint review, resolution 3). Specs hand a
  # client to a check by keyword, or stub these two methods when the check is built by RunCheckJob.
  module KitAccess
```

The one place checks get a Kit client and the connection state. Slice 2 filled in both methods; before it they raised and answered `nil`.

```ruby
    # A client holding a fresh access token. Kit::TokenManager refreshes first when fewer than 24 hours are left, and
    # raises Kit::NotConnected or Kit::ConnectionLost when there is nothing to refresh.
    def self.client
      client_for(Kit::TokenManager.fresh_token)
    end
```

A client built from `Kit::TokenManager.fresh_token`, which refreshes first when fewer than 24 hours are left and raises `NotConnected` or `ConnectionLost` with no Kit call when there is nothing to use. It now goes through `client_for` (next) so there is one place that builds a client.

```ruby
    # A client for a token the caller already has. token_health asks the token manager itself (it must time the step and
    # tell a refresh failure from an account failure), so it builds its client here and never names Kit::Client.
    def self.client_for(token)
      Kit::Client.new(access_token: token)
    end
```

New in Slice 3. `token_health` has to ask for the token itself, so it can tell a failure of the refresh step from a failure of the account call and time them apart. It then needs a client for that token, and `client_for` builds one. This keeps the name `Kit::Client` out of the check, which the boundary spec requires.

```ruby
    # What the board and the checks may know about the connection: five facts, never a token. nil when there is none.
    # id is the row's id in the kit database: Milestone rows carry it, and no foreign key can join the two files.
    def self.connection_state
      connection = KitConnection.current
      return nil unless connection

      {
        status: connection.status, expires_at: connection.expires_at,
        refresh_reuse_accepted: connection.refresh_reuse_accepted, baseline_total: connection.baseline_total, id: connection.id
      }
    end
  end
end
```

Five facts from the current row (status, expiry, reuse flag, baseline and, new in Slice 3, its `id`) or `nil`. Never a token. The `id` is there because a `Milestone` row stores the connection's id as a plain number: the connection lives in another SQLite file, so Rails cannot join the two, and the milestone check matches them by this value.

### src/app/services/canary/manifest.rb
<!-- sha: 49f708b4bd57 -->

Reads `config/app_manifest.yml`, checks it and answers questions about it. `load` collects every problem it finds, each naming the check id or the endpoint, and raises `Canary::Manifest::Invalid` with all of them, so one run shows everything to fix. It also writes the text of `config/recurring.yml`. See [Ruby classes and modules](../01-ruby.md).

```ruby
require "fugit"
require "json_schemer"
require "yaml"
```

Three `require` lines load the libraries the file uses: `fugit` (reads schedules the way Solid Queue does), `json_schemer` (JSON Schema checks) and `yaml`.

```ruby
module Canary
  # Reads config/app_manifest.yml, checks it, and answers questions about it (CON-days-since-003 sections 1.1,
  # 2 and 5). It is loaded once at boot by config/initializers/canary_manifest.rb, so a bad manifest stops the
  # app from starting (AC-042). load raises Canary::Manifest::Invalid listing every problem it found, each one
  # naming the check id or the endpoint, so one run shows everything to fix.
```

A `module Canary` namespace and a comment: the manifest is read once at boot, so a bad manifest stops the app from starting (AC-042), and every problem is reported together.

```ruby
  #
  # Reading order: YAML.safe_load, the APP_MANIFEST JSON schema, then the rules a schema cannot say: exactly
  # the six check ids, each class exists and matches its id, every endpoint is a known Kit endpoint with a schema
  # file, every GET endpoint has a drift call, every schedule parses the way Solid Queue parses it.
```

The reading order: safe YAML first, then the `APP_MANIFEST` JSON schema, then the rules a schema cannot say (the six ids, the classes exist, the endpoints are known, the schedules parse).

```ruby
  class Manifest
    class Invalid < StandardError; end
```

`class Manifest` and a small error class `Invalid < StandardError`. Our own error class lets callers rescue exactly this problem.

```ruby
    # One entry of checks:. check_class is looked up when asked, so a bad class is reported by load, not here.
    Check = Data.define(:id, :class_name, :priority, :triggers, :schedule, :timeout_s) do
      def check_class = class_name.constantize
      def scheduled? = triggers.include?("schedule")
      def event_triggered? = triggers.include?("event")
    end
```

`Check = Data.define(...) do ... end` makes an unchangeable value with six fields and three small methods. `check_class` turns the class name text into the class (`constantize`), only when asked, so a bad class is reported by `load` and not here. `scheduled?` and `event_triggered?` test the `triggers` list. `def x = expr` is the one-line method form.

```ruby
    PATH = Rails.root.join("config/app_manifest.yml")
    CONTRACTS_DIR = Rails.root.join("config/contracts")
    CHECK_IDS = %w[contract_drift webhook_round_trip signature_replay token_health milestone_correctness rate_budget].freeze
```

The file paths and the six check ids. `%w[a b c]` is an array of strings written without quotes. `.freeze` stops any change.

```ruby
    # The task Rails generated for production in config/recurring.yml. Kept as it was.
    CLEANUP_TASK = {
      "clear_solid_queue_finished_jobs" => {
        "command" => "SolidQueue::Job.clear_finished_in_batches(sleep_between_batches: 0.3)",
        "schedule" => "every hour at minute 12"
      }
    }.freeze
```

`CLEANUP_TASK` is the task Rails generated in `config/recurring.yml`, kept exactly as it was. Solid Queue runs it to delete old finished jobs.

```ruby
    RECURRING_HEADER = <<~TEXT.freeze
      # Generated by `bin/rails canary:write_recurring` from config/app_manifest.yml. Do not edit by hand:
      # spec/canary/manifest_spec.rb fails when this file and the manifest disagree (AS A-AS-03, QA-09).
      # Solid Queue 1.7.2 reads recurring tasks only from this file, and only in production here, so a
      # development server never calls Kit every hour.
    TEXT
```

`RECURRING_HEADER` is a heredoc (`<<~TEXT`): a multi-line string where the `~` removes the shared indentation. It warns not to edit the generated file by hand.

```ruby
    class << self
      # The manifest the app runs with. Loaded on first use, and by the boot hook.
      def current
        @current ||= load
      end
```

`class << self` opens a block where every `def` becomes a class method (called as `Canary::Manifest.current`). `current` loads the manifest once and keeps it (`@current ||= load` means "assign only if empty").

```ruby
      def boot!(path: PATH)
        @current = load(path)
      end
```

`boot!` loads from a path and stores the result. The initializer calls it.

```ruby
      def reset!
        @current = nil
      end
```

`reset!` forgets the stored manifest. Specs use it to leave nothing behind.

```ruby
      delegate :app, :launch_date, :milestone_tag, :milestones, :events, :endpoints, :checks, :check, :scheduled_checks,
               :event_triggered_ids, :get_endpoint_ids, :recurring_tasks, :recurring_yaml, to: :current
```

`delegate ... to: :current` makes each listed class method forward to the loaded manifest, so callers write `Canary::Manifest.checks`.

```ruby
      def load(path = PATH, contracts_dir: CONTRACTS_DIR)
        data = parse(path)
        problems = Validation.new(data, contracts_dir: contracts_dir).problems
        raise Invalid, "Invalid app manifest (#{path}): #{problems.join('; ')}" if problems.any?

        new(data, contracts_dir: contracts_dir)
      end
```

`load` parses the file, asks `Validation` for every problem, and raises one `Invalid` with all of them joined by `; `. A good file becomes a `Manifest` object with `new`.

```ruby
      private
```

`private` inside `class << self` makes the helper below a private class method.

```ruby
      def parse(path)
        data = YAML.safe_load_file(path)
        raise Invalid, "Invalid app manifest (#{path}): the file is not a mapping" unless data.is_a?(Hash)

        data
      rescue Psych::Exception, SystemCallError => e
        raise Invalid, "Invalid app manifest (#{path}): cannot read it (#{e.class.name})"
      end
```

`parse` reads the YAML with `safe_load_file`, which refuses arbitrary Ruby objects. A file that is not a mapping is refused. A read error or a YAML syntax error (`Psych::Exception`, `SystemCallError`) is turned into one `Invalid` that names the path and the class, never the YAML text.

```ruby
    end
```

`end` closes `class << self`.

```ruby
    attr_reader :app, :endpoints, :events, :milestones, :checks
```

`attr_reader` makes five getter methods for the instance variables.

```ruby
    def initialize(data, contracts_dir: CONTRACTS_DIR)
      @app = data.fetch("app")
      @endpoints = data.fetch("endpoints")
      @events = data.fetch("events")
      @milestones = data.fetch("milestones")
      @checks = data.fetch("checks").map do |c|
        Check.new(id: c["id"], class_name: c["class"], priority: c["priority"], triggers: c["triggers"], schedule: c["schedule"], timeout_s: c["timeout_s"])
      end
      @contracts_dir = contracts_dir
    end
```

`initialize` pulls each section out with `fetch` (which raises if a key is missing) and turns every check hash into a `Check`. `map` builds a new list.

```ruby
    def launch_date = Date.iso8601(app.fetch("launch_date"))
    def milestone_tag = app.fetch("milestone_tag")
    def check(id) = checks.find { |c| c.id == id } || raise(KeyError, "no check #{id.inspect} in the manifest")
    def scheduled_checks = checks.select(&:scheduled?)
    def event_triggered_ids = checks.select(&:event_triggered?).map(&:id)
```

Small question methods: the launch date as a real `Date`, the milestone tag, the check by id (`find`, or a `KeyError` that names the id), the scheduled checks and the ids of event-triggered ones. `&:scheduled?` is shorthand for a block that calls the method.

```ruby
    # The endpoint ids contract_drift must call: the ones whose method in endpoints.json is GET.
    def get_endpoint_ids
      table = JSON.parse(@contracts_dir.join("endpoints.json").read)
      endpoints.select { |id| table.dig(id, "method") == "GET" }
    end
```

`get_endpoint_ids` lists the endpoints that are GET calls, read from `endpoints.json`. `contract_drift` must have a call for each one.

```ruby
    # { "canary_check_<id>" => { "class" => "RunCheckJob", "args" => [id], "schedule" => "..." } }, one per scheduled check.
    def recurring_tasks
      scheduled_checks.to_h do |c|
        [ "canary_check_#{c.id}", { "class" => "RunCheckJob", "args" => [ c.id ], "schedule" => c.schedule } ]
      end
    end
```

`recurring_tasks` builds the hash Solid Queue wants, one entry per scheduled check: the job class, its argument (the check id) and the schedule. `to_h do ... end` turns each item into a key and value.

```ruby
    # The text of config/recurring.yml: the cleanup task plus one task per scheduled check, production only.
    def recurring_yaml
      RECURRING_HEADER + { "production" => CLEANUP_TASK.merge(recurring_tasks) }.to_yaml.delete_prefix("---\n")
    end
```

`recurring_yaml` is the whole text of `config/recurring.yml`: the header, then the production tasks as YAML (`to_yaml` starts with `---`, which `delete_prefix` removes). `canary:write_recurring` saves it and a spec fails if the saved file differs.

```ruby
    # The rules. Collects every problem instead of stopping at the first.
```

A comment. The `Validation` class collects every problem instead of stopping at the first.

```ruby
    class Validation
      SCHEMA = JSONSchemer.schema(CONTRACTS_DIR.join("app_manifest.schema.json"))
```

`SCHEMA` is the `APP_MANIFEST` JSON schema, loaded once.

```ruby
      def initialize(data, contracts_dir:)
        @data = data
        @contracts_dir = contracts_dir
        @problems = []
      end
```

`initialize` stores the data, the contracts folder and an empty list of problems.

```ruby
      def problems
        schema_problems
        check_rules
        endpoint_rules
        launch_date_rule
        @problems
      end
```

`problems` runs the four groups of rules and answers the list. Each rule adds to `@problems`.

```ruby
      private
```

`private` starts the rule methods.

```ruby
      def schema_problems
        SCHEMA.validate(@data).each do |error|
          @problems << "#{describe(error['data_pointer'])}: #{error['error']}"
        end
      end
```

`schema_problems` asks the schema for its errors and writes each as `<where>: <what>`. `<<` appends to an array.

```ruby
      # "/checks/0/id" becomes "check delivery_reconciliation", "/endpoints/0" becomes "endpoint https://...".
      def describe(pointer)
        case pointer
        when %r{\A/checks/(\d+)}
          entry = Array(@data["checks"])[Regexp.last_match(1).to_i]
          "check #{entry.is_a?(Hash) ? entry['id'] : "##{Regexp.last_match(1)}"}"
        when %r{\A/endpoints/(\d+)}
          "endpoint #{Array(@data['endpoints'])[Regexp.last_match(1).to_i]}"
        else
          pointer.presence || "manifest"
        end
      end
```

`describe` turns a JSON pointer like `/checks/0/id` into words that name the check or the endpoint, so the message says `check token_health`, not a position. `case pointer when %r{...}` matches a regular expression, and `Regexp.last_match(1)` is the first captured group, here the index.

```ruby
      def entries
        Array(@data["checks"]).select { |entry| entry.is_a?(Hash) }
      end
```

`entries` is the list of checks that are hashes, so a wrong entry cannot crash the later rules.

```ruby
      def check_rules
        ids = entries.map { |entry| entry["id"] }
        (CHECK_IDS - ids).each { |id| @problems << "check #{id}: missing from checks" }
        ids.tally.each { |id, count| @problems << "check #{id}: listed #{count} times" if count > 1 }
        entries.each { |entry| check_entry(entry) }
      end
```

`check_rules` finds ids that are missing (`CHECK_IDS - ids` is array subtraction), ids listed more than once (`tally` counts each), then checks each entry.

```ruby
      def check_entry(entry)
        id = entry["id"]
        name = entry["class"].to_s
        klass = name.safe_constantize
        expected = "Canary::Checks::#{id.to_s.camelize}"
        if klass.nil?
          @problems << "check #{id}: class #{name} does not exist"
        elsif !(klass.is_a?(Class) && klass < Canary::Checks::Base)
          @problems << "check #{id}: class #{name} is not a Canary::Checks::Base"
        end
        @problems << "check #{id}: class must be #{expected}, not #{name}" if CHECK_IDS.include?(id) && name != expected
        return unless Array(entry["triggers"]).include?("schedule") && entry["schedule"].is_a?(String)

        parsed = Fugit.parse(entry["schedule"])
        @problems << "check #{id}: schedule #{entry['schedule'].inspect} is not a schedule Solid Queue can read" unless parsed.instance_of?(Fugit::Cron)
      end
```

`check_entry` looks the class up with `safe_constantize` (it answers `nil` instead of raising). It reports a class that does not exist, one that is not a `Base`, and one whose name does not match its id (`contract_drift` must be `Canary::Checks::ContractDrift`, from `camelize`). Then, for a scheduled check, `Fugit.parse` reads the schedule text the way Solid Queue does, and anything that is not a cron schedule is reported.

```ruby
      def endpoint_rules
        table = JSON.parse(@contracts_dir.join("endpoints.json").read)
        Array(@data["endpoints"]).each do |id|
          row = table[id]
          next @problems << "endpoint #{id}: not in endpoints.json (external_deps.json)" unless row

          schema_file = @contracts_dir.join("#{row['schema'].to_s.downcase}.schema.json")
          @problems << "endpoint #{id}: schema file #{schema_file.basename} is missing" unless schema_file.exist?
          next unless row["method"] == "GET"

          @problems << "endpoint #{id}: a GET endpoint with no drift call in Canary::Checks::ContractDrift::CALLS" unless Canary::Checks::ContractDrift::CALLS.key?(id)
        end
      end
```

`endpoint_rules` looks each endpoint up in `endpoints.json`. An unknown one, a missing schema file, or a GET endpoint with no call in `ContractDrift::CALLS` is reported. `next @problems << ...` skips to the next endpoint after recording.

```ruby
      def launch_date_rule
        Date.iso8601(@data.dig("app", "launch_date").to_s)
      rescue Date::Error
        @problems << "app.launch_date: not a real date"
      end
```

`launch_date_rule` asks `Date.iso8601` to read the date. `rescue Date::Error` inside a `def` turns a bad date into a problem.

```ruby
    end
  end
end
```

The `end`s close `Validation`, `Manifest` and the module.

### src/app/services/canary/note_templates.rb
<!-- sha: c1084e0c41c3 -->

Builds the public title and note of an incident from the failing `CheckRun`. The frame is fixed and only the summary changes per check. No language model and no network: plain string templates.

```ruby
module Canary
  # Builds the public title and note of an incident from the failing CheckRun (CON-days-since-003 section 2.2).
  # No LLM and no network: plain string templates. The frame is fixed; only the summary differs per check.
  # The summaries read ids, statuses and paths from the evidence, and never a free-text exception message.
  # The model masks the result again on save (Evidence.mask), so this is not the only line of defence.
```

A comment. The summaries read ids, statuses and paths from the evidence, never a free-text exception message. The model masks the result again on save, so this is not the only line of defence.

```ruby
  module NoteTemplates
```

`module NoteTemplates`.

```ruby
    FRAME = "%<check_id>s failed at %<opened_at>s: %<summary>s. Evidence below. Cause not yet classified.".freeze
```

`FRAME` is a `format` template. `%<name>s` is a named slot filled with a string.

```ruby
    def self.note(check_run)
      format(FRAME, check_id: check_run.check_id, opened_at: check_run.ran_at.utc.iso8601, summary: summary(check_run))
    end
```

`note` fills the frame with the check id, the run time in UTC ISO 8601 and the summary.

```ruby
    def self.title(check_run)
      evidence = check_run.evidence || {}
      return "#{check_run.check_id} could not run" if check_run.status == "error"

      case check_run.check_id
      when "contract_drift" then "#{drifted_ids(evidence).to_sentence} changed"
      when "webhook_round_trip" then round_trip_title(evidence)
      when "signature_replay" then "Webhook signature check answered the wrong status"
      when "rate_budget" then "Kit call rate is too high"
      when "token_health" then token_health_title(evidence)
      when "milestone_correctness" then milestone_title(evidence)
      else "#{check_run.check_id} failed"
      end
    end
```

`title` returns a short title. An error run is `<check> could not run`. Otherwise `case` chooses by check id, and an unknown check gets a plain default. Slice 3 adds the last two checks: `token_health` and `milestone_correctness` each hand the evidence to a helper below that picks the wording. `to_sentence` joins a list as `a, b and c`.

```ruby
    def self.summary(check_run)
      evidence = check_run.evidence || {}
      return "the check could not run: #{evidence['error_class'] || 'unknown error'}" if check_run.status == "error"

      case check_run.check_id
      when "contract_drift" then drift_summary(evidence)
      when "webhook_round_trip" then round_trip_summary(evidence)
      when "signature_replay" then replay_summary(evidence)
      when "rate_budget" then "peak #{evidence['peak_per_minute']} Kit calls in one minute, limit 300"
      when "token_health" then token_health_summary(evidence)
      when "milestone_correctness" then milestone_summary(evidence)
      else "the #{check_run.check_id} check reported #{check_run.status}"
      end
    end
    private_class_method :summary
```

`summary` is the sentence that fills the frame. An error run says which class failed (`unknown error` if none). The other checks have their own sentence, and Slice 3 adds one each for `token_health` and `milestone_correctness`. `private_class_method` hides each helper.

```ruby
    def self.drifted_ids(evidence)
      Array(evidence["endpoints"]).select { |e| e["result"] == "drift" }.map { |e| e["id"] }
    end
    private_class_method :drifted_ids
```

`drifted_ids` lists the ids of the endpoints that drifted.

```ruby
    def self.drift_summary(evidence)
      drifted = Array(evidence["endpoints"]).select { |e| e["result"] == "drift" }
      "Kit's #{drifted.map { |e| e['id'] }.to_sentence} response is missing or changed #{drifted.flat_map { |e| e['paths'] }.join(', ')}"
    end
    private_class_method :drift_summary
```

`drift_summary` says which responses are missing or changed, with the JSON paths.

```ruby
    def self.round_trip_title(evidence)
      case evidence["failure"]
      when "no_event" then "No webhook within #{evidence['wait_seconds']} s"
      when "endpoint_not_active" then "Webhook endpoint is #{evidence['endpoint_status']}"
      when "endpoint_missing" then "Webhook endpoint is not listed"
      when "rejected" then "Kit refused the canary subscriber"
      else "webhook_round_trip failed"
      end
    end
    private_class_method :round_trip_title
```

`round_trip_title` picks a title from the word in `failure`.

```ruby
    def self.round_trip_summary(evidence)
      case evidence["failure"]
      when "no_event" then "no subscriber.created for subscriber #{evidence['subscriber_id']} within #{evidence['wait_seconds']} s"
      when "endpoint_not_active" then "endpoint #{evidence['endpoint_id']} is #{evidence['endpoint_status']}"
      when "endpoint_missing" then "endpoint #{evidence['endpoint_id']} is not listed"
      when "rejected" then "Kit refused the canary subscriber with HTTP #{evidence['http_status']}"
      else "the webhook round trip failed"
      end
    end
    private_class_method :round_trip_summary
```

`round_trip_summary` does the same for the sentence.

```ruby
    # token_health: a lost login first, then a 401 (whose step says who refused: the token URL at "refresh", the account
    # call at "account"), otherwise the reuse rule changed.
    def self.token_health_title(evidence)
      return "Kit connection lost" if evidence["status"] == "lost"
      return "Kit refused the client credentials or the refresh token" if refresh_refused?(evidence)
      return "Kit refused the access token" if evidence["http_status"] == 401

      "Kit's refresh token rules changed"
    end
    private_class_method :token_health_title
```

`token_health_title` reads the evidence the check stored and picks one of four titles. The order of the `return ... if` lines is the order of priority: a lost connection first, then a 401 at the refresh step, then a 401 at the account call, and anything else must be the reuse rule. The two 401 lines are split because the check records which step failed. At the `refresh` step the answer came from Kit's token URL, so Kit refused our client credentials or the refresh token. Only at the `account` step did Kit refuse the access token itself. Before this change both were titled as a refused access token, which named the wrong fault in public text. `evidence["status"] == "lost"` compares the stored connection status with a string. A line starting with `return ... if` is a guard clause: it ends the method early. The last line is the value of the method (Ruby returns the last expression).

```ruby
    def self.token_health_summary(evidence)
      return "Kit refused the stored login and it needs to be connected again" if evidence["status"] == "lost"
      return "Kit refused the client credentials or the refresh token with HTTP 401" if refresh_refused?(evidence)
      return "Kit refused the access token with HTTP 401" if evidence["http_status"] == 401

      before = reuse_word(evidence["refresh_reuse_accepted_before"])
      after = reuse_word(evidence["refresh_reuse_accepted_after"])
      "Kit's refresh token reuse changed from #{before} to #{after}, probably Kit's change"
    end
    private_class_method :token_health_summary

    def self.refresh_refused?(evidence) = evidence["http_status"] == 401 && evidence["step"] == "refresh"
    private_class_method :refresh_refused?

    def self.reuse_word(accepted) = accepted ? "accepted" : "refused"
    private_class_method :reuse_word
```

The same four cases as sentences. `refresh_refused?` is the one test for the refresh-step 401, so the title and the sentence cannot disagree. It is true only when the status is 401 and the stored step is `"refresh"`; `&&` means both must hold. For the reuse change the text is built from the two stored booleans, so it reads "from accepted to refused" or the other way round, never a fixed direction. `reuse_word` is an endless method (`def name(args) = expression`, Ruby 3.0 and later) that turns `true` into `accepted` and `false` into `refused` with a ternary `? :`. The sentence names Kit as the likely cause because nothing on our side changes that rule.

```ruby
    # milestone_correctness: the smallest threshold is in the title, every one is in the summary.
    def self.overdue_rows(evidence) = Array(evidence["overdue"]).sort_by { |row| row["threshold"] }
    private_class_method :overdue_rows

    def self.missing_thresholds(evidence) = Array(evidence["missing"]).sort
    private_class_method :missing_thresholds
```

Two small readers for the milestone evidence. `Array(x)` turns `nil` into `[]` and leaves an array alone, so a missing key does not break the text. `sort_by { |row| row["threshold"] }` orders the overdue rows by threshold, smallest first, so the title always names the smallest one however the evidence was stored.

```ruby
    def self.milestone_title(evidence)
      overdue = overdue_rows(evidence)
      return "Milestone #{overdue.first['threshold']} is not tagged" if overdue.any?
      return "Milestone #{missing_thresholds(evidence).first} has no record" if missing_thresholds(evidence).any?

      "milestone_correctness failed"
    end
    private_class_method :milestone_title
```

The title names the smallest milestone with a problem. An overdue (untagged) row comes first, then a missing row, and the last line is a plain default for evidence that has neither. `overdue.first['threshold']` takes the first row of the sorted list and reads its threshold. `any?` is true when the list is not empty.

```ruby
    def self.milestone_summary(evidence)
      parts = []
      parts << overdue_sentence(evidence) if overdue_rows(evidence).any?
      parts << missing_sentence(evidence) if missing_thresholds(evidence).any?
      parts.join("; ").presence || "milestone_correctness reported a problem"
    end
    private_class_method :milestone_summary
```

The summary collects up to two sentences. `parts << x` appends to an array. `parts.join("; ")` glues them with a semicolon when both rules failed. `.presence` is an Active Support method that gives `nil` for an empty string, so `||` then falls back to a plain sentence.

```ruby
    def self.overdue_sentence(evidence)
      overdue_rows(evidence).map do |row|
        "milestone #{row['threshold']} was reached #{row['age_minutes']} #{'minute'.pluralize(row['age_minutes'])} ago and has no tag yet"
      end.to_sentence
    end
    private_class_method :overdue_sentence
```

One clause per overdue row, joined with `to_sentence` ("a, b and c"). `'minute'.pluralize(n)` is an Active Support method that gives `minute` for 1 and `minutes` otherwise. It reads thresholds and whole-number ages only, never an id or a name.

```ruby
    def self.missing_sentence(evidence)
      missing = missing_thresholds(evidence)
      list = missing.one? ? "milestone #{missing.first} was" : "milestones #{missing.to_sentence} were"
      "Kit reports #{evidence['total_count']} subscribers but #{list} never recorded"
    end
    private_class_method :missing_sentence
```

The sentence for rule 2. `missing.one?` is true when the list has exactly one item, and the verb is chosen to match (`was` or `were`). The total comes from the evidence, so the owner sees Kit's number and the thresholds it should have produced.

```ruby
    def self.replay_summary(evidence)
      statuses = Array(evidence["probes"]).map { |probe| probe["status"] }
      "our webhook endpoint answered #{statuses.join(', ')}, expected 401, 401, 401, 200"
    end
    private_class_method :replay_summary
```

`replay_summary` lists the four statuses our endpoint gave against the expected `401, 401, 401, 200`.

```ruby
  end
end
```

The `end`s close the module and the namespace.

### src/app/services/board/summary.rb
<!-- sha: 2f63190ff92a -->

The one object behind the public board. The HTML page and `/incidents.json` both read it, so they cannot disagree. It only reads: it never calls Kit and never writes a row. A service object is a plain Ruby class that holds one piece of logic, away from controllers and models. See [services](../02-rails.md#services-and-the-board-object) and [the board](../04-our-app.md#the-public-board-slice-5).

```ruby
module Board
  # Everything the public board shows, worked out once per request (CON-days-since-003 sections 2 and 2.3, AS
  # section 3). The HTML page and /incidents.json both read this one object, so they cannot disagree. It only reads:
  # it never calls Kit and never writes a row.
  #
  # Summary.build loads the rows. Summary.new takes plain values and touches no database and no ENV, so the property
  # specs can run it thousands of times in memory. Incidents may be any object that answers the Incident readers.
  class Summary
    # CON-days-since-003 section 7: a cause we do not know raises, so a wrong sign is never drawn.
```

`module Board` is a namespace, like a TypeScript namespace or a Python package. The comment block says what the class is for. `Summary.build` loads rows from the database. `Summary.new` takes plain values and touches no database and no ENV. That split is what lets the property specs run it thousands of times in memory.

```ruby
    class UnknownCause < StandardError; end
```

`class Summary` opens the class. `UnknownCause` is our own error class. `class X < StandardError; end` is the usual one-line way to make an exception type. CON-003 section 7 says an unknown cause must raise, so a wrong sign is never drawn.

```ruby
    Sign = Data.define(:days, :state, :reset_at)
    CheckRow = Data.define(:id, :priority, :status, :ran_at, :duration_ms)
    # One incident as the page shows it: the INCIDENT fields with real times, plus the masked evidence.
    Entry = Data.define(
      :id, :check_id, :title, :state, :cause, :opened_at, :closed_at, :ttf_minutes, :human_minutes,
      :found_while_building, :note, :github_issue_url, :evidence
    )

    # Which causes feed which sign (section 2.3): Kit surprises feed the Kit sign, ours and infra feed ours.
```

`Data.define` makes a small immutable value type, like a frozen dataclass in Python or a readonly interface in TypeScript. `Sign` is one sign (days, state, reset time). `CheckRow` is one line of the checks list. `Entry` is one incident as the page shows it: the INCIDENT fields with real `Time` values, plus the masked evidence. Data objects compare equal when all their fields are equal, which the specs rely on.

```ruby
    SIGN_CAUSES = { kit: %w[kit], ours: %w[ours infra] }.freeze
    KNOWN_CAUSES = (SIGN_CAUSES.values.flatten + [ "pending" ]).freeze
```

The rule from CON-003 section 2.3 as data. The Kit sign listens to cause `kit`. The ours sign listens to `ours` and `infra`. `KNOWN_CAUSES` adds `pending`, which feeds no sign (rule C-5). `.freeze` makes the constants read-only.

```ruby
    attr_reader :now, :launch_date, :connection

    # The rows for one request: the manifest, every incident, the latest run of each manifest check, and the
    # Kit connection state.
```

`attr_reader` makes read-only getters for `now`, `launch_date` and `connection`. The page uses them.

```ruby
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
```

`build` is the one place that reads the database. It takes the manifest (launch date and the six checks in manifest order), all incidents newest first (`order(opened_at: :desc, id: :desc)`, tie broken by id), the latest run of each check, and the Kit connection state. `to_a` runs the query now, so the object holds plain rows. `now:` is a keyword argument with a default.

```ruby
    def self.latest_runs(ids)
      ids.to_h { |id| [ id, CheckRun.where(check_id: id).order(ran_at: :desc, id: :desc).first ] }.compact
    end
    private_class_method :latest_runs
```

One query per manifest check: the newest `CheckRun` by `ran_at`, id as the tie breaker. Each query is answered by the `(check_id, ran_at)` index, so the count of queries is six however many runs exist. `.first` returns `nil` for a check that never ran and `.compact` drops those pairs. Runs of ids the manifest does not list are never read, which is how a check removed from the manifest disappears (AC-040). `private_class_method` hides the method from outside.

```ruby
    def initialize(now:, launch_date:, checks:, incidents:, latest_runs:, connection:)
      @now = now
      @launch_date = launch_date
      @checks = checks
      @incidents = incidents
      @latest_runs = latest_runs
      @connection = connection_symbol(connection)
      incidents.each { |incident| check_cause!(incident) }
    end
```

The pure constructor. It stores its inputs. `connection_symbol` turns the Kit connection hash into one word, so the expiry time, the baseline and the rest are not kept at all (privacy review R10). Then every incident's cause is checked once, so a bad value raises at once, for `signs` and `to_h` alike.

```ruby
    # { kit: Sign, ours: Sign }, by the decision table in CON-days-since-003 section 2.3.
    def signs
      @signs ||= SIGN_CAUSES.to_h { |name, causes| [ name, sign_for(causes) ] }
    end
```

The decision table. `to_h` on a hash of pairs builds a hash from a block. `||=` caches the answer, so asking twice costs nothing.

```ruby
    # One row per manifest check, in manifest order. A check with no run is never_run.
    def checks
      @checks.map do |check|
        run = @latest_runs[check.id]
        CheckRow.new(id: check.id, priority: check.priority, status: run ? run.status : "never_run", ran_at: run&.ran_at, duration_ms: run&.duration_ms)
      end
    end
```

One `CheckRow` per manifest check, in manifest order. `run&.ran_at` is the safe-navigation operator: it gives `nil` if `run` is `nil`. A check with no run gets the status `never_run`.

```ruby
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
```

The month block. `start` is the first second of the UTC month of `now`. An incident counts when its `opened_at` falls inside that month, whatever its state. The median is taken over the closed ones only (`filter_map` keeps the non-nil values). Human minutes are summed, with `nil` counted as 0. The hash has string keys because it goes straight into the JSON.

```ruby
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
```

The timeline for the page. `@timeline ||=` builds the list the first time and keeps it, because the page asks for it twice (once to test for empty, once to loop) and `incidents` asks again. `sort_by` with an array key sorts by `opened_at` then `id`, and `reverse` makes it newest first with the higher id first on a tie. Each incident becomes an `Entry`. The state is worked out from `closed_at`, so any object with the incident readers works. The `.freeze` after the `end` makes the kept list read-only, so no caller can change what the next caller sees.

```ruby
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
```

The INCIDENT objects of the JSON: the same order, times as text, and no evidence, no `last_failed_at`, no `classified_at`. The schema allows exactly these keys.

```ruby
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
```

The whole BOARD_JSON object. Every time goes through `iso`, which writes whole seconds and a `Z`. Rails' own JSON encoding would add `.000`, which the contract does not show, and the schema would not notice (its time fields are plain strings), so the specs check the format with a regular expression.

```ruby
    private
```

Everything below is private: helpers for the methods above.

```ruby
    def sign_for(causes)
      closed = @incidents.select { |incident| incident.closed_at && causes.include?(incident.cause) }
      reset_at = closed.map(&:closed_at).max || launch_start
      Sign.new(days: days_since(reset_at), state: investigating?(causes) ? "investigating" : "ok", reset_at: reset_at)
    end
```

One sign. Take the closed incidents of its causes. The reset time is the latest `closed_at` among them (rule C-2), or the start of the launch day when there is none (C-1). Open incidents and `pending` ones never move it (C-3, C-4, C-5).

```ruby
    # C-3: an open incident nobody has classified touches both signs. C-4: an open one classified to this sign.
    def investigating?(causes)
      @incidents.any? { |incident| incident.closed_at.nil? && (incident.cause.nil? || causes.include?(incident.cause)) }
    end
```

When a sign says `investigating`. An open incident with no cause (C-3) touches both signs. An open one with a cause touches only its own sign (C-4). `any?` stops at the first match.

```ruby
    def launch_start = Time.utc(launch_date.year, launch_date.month, launch_date.day)
```

The launch date as midnight UTC. `Time.utc(y, m, d)` builds a `Time` in UTC.

```ruby
    # Whole UTC days, never negative.
    def days_since(reset_at) = [ (now.getutc.to_date - reset_at.getutc.to_date).to_i, 0 ].max
```

Whole UTC calendar days between the reset and now, never below zero. `getutc` returns a UTC copy and leaves the original alone (plain `utc` would change the object you passed in). This is why the answer does not depend on `Time.zone`.

```ruby
    # The middle value of the sorted list; two middle values give their mean, rounded down. Nil for an empty list.
    def median(values)
      return nil if values.empty?

      sorted = values.sort
      middle = sorted.size / 2
      sorted.size.odd? ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    end
```

The median. One middle value for an odd count. For an even count, the mean of the two middle values, rounded down by integer division, because the schema says `integer`. `nil` for an empty list.

```ruby
    def iso(time) = time&.getutc&.iso8601
```

`time&.getutc&.iso8601` is `nil` for `nil`, else whole seconds with a `Z`.

```ruby
    # Only the status of the Kit connection is kept. The expiry, the baseline and the rest never reach a page.
    def connection_symbol(state)
      return :not_connected if state.nil?

      (state[:status] || state["status"]).to_s == "lost" ? :lost : :connected
    end
```

Keeps only the word `lost`, or `not_connected` for `nil`, or `connected` for anything else. The state may be a hash with symbol or string keys.

```ruby
    def check_cause!(incident)
      return if incident.cause.nil? || KNOWN_CAUSES.include?(incident.cause)

      raise UnknownCause, "incident #{incident.id} has the cause #{incident.cause.inspect}"
    end
  end
end
```

The guard. A `nil` cause is fine (an open incident not yet classified). A known cause is fine. Anything else raises `UnknownCause`. A trailing `!` in a Ruby method name is a convention for "this one is strict".

### src/app/models/kit_connection.rb
<!-- sha: 79f582753586 -->

One row: the single Kit account the owner connected. It holds the two tokens (encrypted in the file), when the access token expires, whether the connection is `active` or `lost`, the result of the refresh reuse probe, and the subscriber total seen at connect time (the milestone baseline). `Kit::TokenManager` is the only code that changes it. See [encryption at rest](../02-rails.md).

```ruby
# The stored Kit connection (AS section 4, CON-days-since-001 section 1.2). Both tokens are encrypted at rest with
# Active Record encryption (I-08): non-deterministic, and plain text in the column is an error. A model never calls a
# service, so the refreshing lives in the token manager service, which only reads and writes this class.
class KitConnection < KitRecord
  STATUSES = %w[active lost].freeze
```

The class, stored in the `kit_connections` table of the kit database. It inherits from `KitRecord`, so it reads and writes the kit file. The constant `STATUSES` lists the two allowed states.

```ruby
  encrypts :access_token, :refresh_token

  # Keeps both tokens out of #inspect and out of the logged attributes, besides the :token filter.
  self.filter_attributes += [ :access_token, :refresh_token ]
```

`encrypts` makes Active Record encrypt both columns before writing and decrypt after reading, so the SQLite file never holds a token in plain text. They are not deterministic (the same token encrypts differently every time), so they cannot be searched. `filter_attributes` hides them from `inspect` and from logs.

```ruby
  validates :status, inclusion: { in: STATUSES }
  validates :kit_account_id, presence: true, uniqueness: true
  validates :expires_at, presence: true
  validates :baseline_total, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
```

The validations: the status must be one of the two words, an account id must exist and be unique (one row per Kit account), the expiry must exist, and the baseline must be a number that is zero or more.

```ruby
  # The connection the app uses: the active row, else the row touched last (so /admin can say "lost"), else nil.
  def self.current
    find_by(status: "active") || order(updated_at: :desc, id: :desc).first
  end
```

`current` is the connection the app uses: the active row if there is one, else the most recently touched row (so the panel can say "lost"), else `nil`.

```ruby
  def lost? = status == "lost"
end
```

A small question method so views and services do not compare strings.

### src/app/models/kit_record.rb
<!-- sha: 6fa8be22c5ea -->

The base class for every table in the separate `kit` database. It is abstract, so it has no table of its own, and `connects_to` points it and its children at `storage/*_kit.sqlite3`. The Kit connection lives in its own file so a token refresh, which holds the write lock while it waits for Kit, can never block a webhook insert in the main file. See [multiple databases](../02-rails.md).

```ruby
# Base class for the tables that live in the kit database file (storage/<env>_kit.sqlite3). Today that is only
# KitConnection. A separate file means a token refresh can hold SQLite's one write lock while it waits for Kit,
# and nothing else (webhook inserts, the queue, incidents) ever waits for it.
class KitRecord < ApplicationRecord
  self.abstract_class = true

  connects_to database: { writing: :kit, reading: :kit }
end
```

`self.abstract_class = true` says no table backs this class. `connects_to database: { writing: :kit, reading: :kit }` sends every query from it and its subclasses to the `kit` entry in `config/database.yml`.

### src/app/services/kit/token_manager.rb
<!-- sha: 22cbb90e1e90 -->

The one owner of the stored Kit tokens (AS section 3, CON-001 section 1.2). It hands out a fresh access token, refreshes it when fewer than 24 hours are left, stores the connection the owner approves, and marks the connection lost on `invalid_grant`. Only one refresh can run at a time, even with two callers; see [single flight](../03-kit.md). It opens no incident: the token health check reads the outcome.

```ruby
module Kit
```

The `Kit` namespace. The header comment says how the single flight works: the refresh runs in one transaction in the small kit database file and the row is read again inside it.

```ruby
  # The one owner of the stored Kit tokens (AS section 3, CON-001 section 1.2). It hands out a fresh access token,
  # refreshes it when fewer than 24 hours are left, stores the connection the owner approves, and marks the connection
  # lost when Kit says invalid_grant. It never opens an incident: token_health (Slice 4 Part B) reads the outcome.
  #
  # Single flight: a refresh runs inside one database transaction in the kit database file, and the row is read again
  # inside it, so two callers can never both spend the same refresh token. The second caller waits for the write
  # lock, sees a fresh row, and returns it without a Kit call. Only this small file is locked, never the main one.
  # Never call fresh_token or refresh! inside a KitRecord.transaction: the detached thread uses its own connection and
  # would wait for a write lock that its own caller holds.
  class TokenManager
    REFRESH_WINDOW = 24.hours # SPEC section 5.3; exactly 24 hours left is not refreshed
```

`REFRESH_WINDOW` is 24 hours. A token with exactly 24 hours left is not refreshed (the test is strictly less than).

```ruby
    class << self
```

`class << self` opens the class methods, so callers write `Kit::TokenManager.fresh_token` and no object is ever built.

```ruby
      # The access token of the current connection, refreshed first when it is due. Raises NotConnected or
      # ConnectionLost (no Kit call) when there is nothing usable, and a typed Kit::Error when the refresh fails.
      def fresh_token
        connection = usable_connection
        return connection.access_token unless due?(connection)

        refresh_cycle(force: false).access_token
      end
```

`fresh_token` is what every Kit call uses. It finds the usable connection (raising `NotConnected` or `ConnectionLost` with no Kit call if there is none), returns its access token if 24 hours or more remain, and otherwise runs a refresh cycle first.

```ruby
      # The same refresh, whether or not it is due. Returns the connection.
      def refresh!
        usable_connection
        refresh_cycle(force: true)
      end
```

`refresh!` is the same cycle without the 24-hour test, used by the rake task. It still refuses a missing or lost connection first.

```ruby
      # The callback: swap the code for tokens, read the account id and the subscriber total with the new access
      # token, then store. Nothing is stored unless all three Kit calls worked.
      def connect!(code:)
        store_new_connection(oauth.exchange_code(code: code))
      end
```

`connect!` is the OAuth callback. It swaps the code for a token pair and hands the pair to `store_new_connection`, which reads the account and the total before anything is saved.

```ruby
      # The rake task for development: build the connection from the .env tokens. The account id and the total are
      # read first with the .env access token, while it is still valid, so a failure there costs nothing. Only then is
      # the refresh token spent (and probed), and the pair is stored with what was already read: nothing after the
      # spend can fail for a Kit reason. Returns [connection, created]; when a connection already exists nothing is
      # sent to Kit and nothing changes.
      def connect_from_env!(refresh_token:, access_token:)
        existing = KitConnection.current
        return [ existing, false ] if existing

        account_id, total = read_account(access_token)
        body = oauth.refresh(refresh_token: refresh_token)
        probed, reuse = probe_outcome(refresh_token)
        [ save_connection(account_id, probed || body, total, reuse), true ]
      end
```

`connect_from_env!` is for development. If a row exists it returns it with `false` and sends nothing. Otherwise it first reads the account id and total with the `.env` access token (`read_account`), while that token is still valid. Only if both reads work does it spend the refresh token, run the probe and save, using the account id and total already in hand. So the refresh token is never spent and then lost to a failed read. The probe's pair is preferred when Kit accepted the reuse because it is the newest.

```ruby
      private
```

Everything below is internal.

```ruby
      def oauth = Kit::OAuth.new
```

A fresh OAuth object for each call, so no state is shared between threads.

```ruby
      def usable_connection
        connection = KitConnection.current
        raise NotConnected, "no Kit connection has been stored yet" unless connection
        raise ConnectionLost, "the Kit connection is lost, connect again at /auth/kit" if connection.lost?

        connection
      end
```

Reads the current row and raises `NotConnected` when there is none or `ConnectionLost` when it is marked lost, with no Kit call either way.

```ruby
      def due?(connection)
        connection.expires_at - Time.current < REFRESH_WINDOW
      end
```

True when strictly fewer than 24 hours remain. Exactly 24 hours is not due.

```ruby
      # Step A, then step B. Step A is where Kit rotates the refresh token, so from "the request is sent" to "the new
      # pair is committed" it must finish whatever happens to the caller: it runs in its own thread (detached).
      # RunCheckJob wraps a check in Timeout.timeout, which raises into the calling thread; that interrupts the wait
      # for the thread, never the thread itself, and the pair is still stored. (A mask on the caller with
      # Thread.handle_interrupt does not work: Rails turns async exceptions back on around every SQL call.)
      def refresh_cycle(force:)
        connection, spent, lost = detached { refresh_step(force: force) }
        raise lost if lost

        spent ? detached { probe(connection.id, spent) } : connection
      end
```

Step A runs in a separate thread (`detached`), because the moment Kit has the request it rotates the refresh token, and a timeout in the caller must not throw the new pair away. When Step A reports `invalid_grant` the error is raised here, after the row has been committed as lost. Otherwise Step B, the probe, runs in the caller.

```ruby
      # Inside one transaction in the kit file: read the row again, decide, send the refresh, store the new pair.
      # Returns [connection, spent refresh token or nil when nothing was sent, InvalidGrant or nil].
      def refresh_step(force:)
        spent = lost = nil
        connection = KitRecord.transaction do
          current = usable_connection # read again inside the lock
          next current unless force || due?(current)

          spent = current.refresh_token
          begin
            store(current, oauth.refresh(refresh_token: spent))
          rescue InvalidGrant => e
            current.update!(status: "lost") # committed when this block returns, before the error is raised
            lost = e
          end
          current
        end
        [ connection, spent, lost ]
      end
```

Step A. One transaction in the kit file: read the row again (so a second caller that waited for the lock sees the fresh pair and sends nothing), decide, send the refresh and store the new pair. On `invalid_grant` it marks the row lost and returns the error instead of raising, so the status is committed first. It answers the connection, the spent token (or `nil` if nothing was sent) and the error.

```ruby
      # Step B: send the spent refresh token once more (CON-001 section 1.2, DIS-001) and record what Kit says. It runs
      # detached like step A, so a Timeout between Kit's 200 and the commit cannot lose the probe's pair. A timeout
      # before the 200 only interrupts the wait: the thread ends on its own and step A's pair stays stored.
      def probe(connection_id, spent)
        KitRecord.transaction do
          connection = KitConnection.find(connection_id)
          body, reuse = probe_outcome(spent)
          if body
            store(connection, body, refresh_reuse_accepted: true)
          elsif reuse == false
            connection.update!(refresh_reuse_accepted: false)
          end
          connection
        end
      end
```

Step B. Sends the spent token once more and records what Kit does: a 200 means reuse is accepted (and that answer's pair is stored, being newest); `invalid_grant` means refused; anything else is left as not tested. A failure here rolls back only this step, and Step A's pair stays stored.

```ruby
      # [body, flag]: a 200 gives [body, true], invalid_grant gives [nil, false], anything else is "not observed"
      # [nil, nil], logged by class name only.
      def probe_outcome(spent)
        [ oauth.refresh_again(refresh_token: spent), true ]
      rescue InvalidGrant
        [ nil, false ]
      rescue Error => e
        Rails.logger.warn("kit refresh reuse probe not observed: #{e.class.name}")
        [ nil, nil ]
      end
```

Turns the probe's result into a pair of the body and the flag. Errors other than `invalid_grant` are logged by class name only, so no body text reaches the log.

```ruby
      # Both tokens in the same UPDATE; expires_at is now plus what Kit said, never a constant.
      def store(connection, body, **extra)
        connection.update!(
          access_token: body["access_token"], refresh_token: body["refresh_token"],
          expires_at: Time.current + body["expires_in"].seconds, **extra
        )
      end
```

Writes both tokens and the expiry in one `update!`. The expiry is now plus Kit's own `expires_in`, never a constant.

```ruby
      def store_new_connection(body, reuse: nil)
        account_id, total = read_account(body["access_token"])
        save_connection(account_id, body, total, reuse)
      end
```

Builds a client with the new access token, reads the account id and the subscriber total, and only then saves, so a failure on either call stores nothing.

```ruby
      # The account id and the subscriber total, read with the given access token.
      def read_account(access_token)
        client = Kit::Client.new(access_token: access_token)
        [ client.account.dig("account", "id"), client.subscriber_total ]
      end
```

Builds a client with the given access token and returns the account id (`account.id`) and the subscriber total.

```ruby
      # Same account: the row is updated and keeps its baseline. A new account gets its own row, and every other row
      # is marked lost in the same transaction, so there is only ever one active connection.
      def save_connection(account_id, body, total, reuse)
        KitRecord.transaction do
          connection = KitConnection.find_or_initialize_by(kit_account_id: account_id)
          connection.baseline_total = total if connection.new_record?
          connection.status = "active"
          connection.refresh_reuse_accepted = reuse unless reuse.nil?
          store(connection, body)
          KitConnection.where.not(id: connection.id).where(status: "active").update_all(status: "lost")
          connection
        end
      end
```

Finds the row for this account or starts one. The baseline is set only for a new row, so reconnecting the same account keeps it. Any other active row is marked lost, so there is one active connection.

```ruby
      # Runs the block in a new thread and waits for its value. An error inside it is raised here, as if it had run
      # in this thread.
      def detached
        Thread.new do
          Thread.current.report_on_exception = false
          Rails.application.executor.wrap { yield }
        end.value
      end
    end
  end
end
```

Runs the block in a new thread and returns its value, raising any error in the caller. The thread runs inside the Rails executor so it has its own database connection.

