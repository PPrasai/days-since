# db/

Database schema files and seeds.

### src/db/cable_schema.rb
<!-- sha: e856992621c4 -->

The table layout for Solid Cable's database. `db:prepare` loads it in production. Generated.

### src/db/cache_schema.rb
<!-- sha: 31d601250341 -->

The table layout for Solid Cache's database. Generated.

### src/db/migrate/20261201100000_create_milestones.rb
<!-- sha: 4b3d0eb086fa -->

The migration that creates the `milestones` table. A migration is a Ruby file that changes the database shape, and the number in its name is the time it was written, so Rails runs them in order. This one only adds a table, so it is safe on a database that already holds data, and `change` can be undone with a rollback.

```ruby
# One row per milestone threshold reached on one Kit connection (AS section 4). Written by Milestones::Detector, which
# relies on the unique index below as its only guard against two events recording the same milestone. There is no
# foreign key on kit_connection_id: kit_connections lives in the kit database file, and a foreign key cannot cross two
# SQLite files. No email, name or payload column: only ids, the threshold and times.
```

A comment block. The unique index below is the detector's only guard against recording one milestone twice. There is no foreign key, because `kit_connections` is in the kit database file and a SQLite foreign key cannot cross two files. And there is no email, name or payload column: only ids, the threshold and times (the privacy rule).

```ruby
class CreateMilestones < ActiveRecord::Migration[8.1]
```

`class CreateMilestones < ActiveRecord::Migration[8.1]` is a migration class. The `[8.1]` pins the migration to Rails 8.1's behaviour, so a later Rails cannot change what this file does.

```ruby
  def change
```

`def change` holds one description of the change. Rails knows how to reverse a `create_table` by itself, so one method serves both migrate and rollback.

```ruby
    create_table :milestones do |t|
```

`create_table :milestones do |t|` makes the table and hands the block a table builder `t`. Rails adds an integer primary key `id` on its own.

```ruby
      t.bigint :kit_connection_id, null: false
      t.integer :threshold, null: false
      t.bigint :kit_subscriber_id, null: false
```

`t.bigint :kit_connection_id, null: false` is a 64-bit integer column that must not be empty, and `t.integer :threshold, null: false` is a normal integer that must not be empty. `t.bigint :kit_subscriber_id, null: false` is bigint on purpose: Kit's subscriber ids are already over four billion, which does not fit a 32-bit integer.

```ruby
      t.datetime :tagged_at
```

`t.datetime :tagged_at` has no `null: false`, so it may be empty. Empty means "recorded, not yet tagged", and the correctness check looks for exactly that.

```ruby
      t.timestamps
```

`t.timestamps` adds `created_at` and `updated_at` and Rails fills them in on normal saves.

```ruby
    end
```

`end` closes the `create_table` block.

```ruby
    add_index :milestones, [ :kit_connection_id, :threshold ], unique: true
```

`add_index :milestones, [ :kit_connection_id, :threshold ], unique: true` builds an index over the pair of columns and makes the pair unique. The database now refuses a second row for the same connection and threshold. `insert_all(..., unique_by:)` in the detector uses this index to skip the duplicate quietly, which is what makes two events at once safe.

```ruby
  end
end
```

The two `end`s close the `change` method and the class.

### src/db/queue_schema.rb
<!-- sha: f3e108265d3b -->

The table layout for Solid Queue's database: jobs, claimed executions, failed executions, processes and more. `db:prepare` loads it when the `queue` database is new, which is how our dev queue database gets its tables.

### src/db/seeds.rb
<!-- sha: 282871c4b20e -->

The starting data. Rails made this file empty. Slice 4 fills it with the two DIS-001 incidents, the Kit surprises found while building. `script/init.sh` runs it on every start, so it must be safe to run again. See [seeds](../02-rails.md).

```ruby
# Records the app needs in every environment. Idempotent: script/init.sh runs it on every start, and the key of
# each entry is (check_id, title, found_while_building), so a second run finds the row and leaves it as the owner
# last left it (CON-days-since-003 I-09).
```

A comment block. The file is idempotent (running it twice gives the same result) because each entry is found by its check id, title and `found_while_building` flag, and an existing row is left as the owner last left it (contract I-09).

```ruby
#
# The incidents are the Kit surprises found while building (DIS-001). They are closed, cause kit, so on launch the
# Kit sign counts from their closed_at (CON-003 section 2.4). This file is one of the three writers of Incident
# (spec/architecture/boundaries_spec.rb).
```

A comment: the incidents are closed with cause `kit`, so on launch the Kit sign counts from their `closed_at` (section 2.4). This file is one of the three writers of `Incident`, and `boundaries_spec` knows it.

```ruby
#
# The first entry has the frozen text (CON-003 section 5). The second one, the token lifetime that contradicts the
# docs, was approved by the owner (decision D-4). It opens at the capture time of fixtures/external/kit/oauth_token.json,
# the first response that showed 172799 seconds, and closes with the first entry so the Kit sign still counts from
# 2026-11-29T14:15:00Z. Its note only repeats DIS-001 and the fixtures.
```

A comment: the first entry has the frozen text (section 5). The second, the token lifetime that contradicts the docs, was approved by the owner (decision D-4). It opens at 14:06:31, when the first token response (172799 seconds) was captured, and closes at 14:15:00 like the first, so the Kit sign still counts from that time. Its note uses only DIS-001 and the fixtures.

```ruby
dis_001_entries = [
```

`dis_001_entries` starts a list (an array) of hashes, one per incident.

```ruby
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
```

The first entry: the check `token_health`, the title, the opened and closed times (UTC, 15 minutes apart), 15 human minutes and the note. The second entry: same check, the token lifetime title, opened 14:06:31, closed 14:15:00, 10 human minutes, and a note that states what the docs showed and what the first response said. The list closes with `]`.

```ruby
dis_001_entries.each do |entry|
```

A loop over the entries. Each pass names the current one `entry`.

```ruby
  Incident.find_or_create_by!(check_id: entry[:check_id], title: entry[:title], found_while_building: true) do |incident|
```

`find_or_create_by!` looks for a row with these three values and returns it if it exists. If not, it creates it, and runs the block that follows. The `!` means it raises if the new row is invalid. The block runs only for a new row, so an existing row is never changed.

```ruby
    incident.opened_at = entry[:opened_at]
```

Sets the opened time.

```ruby
    incident.closed_at = entry[:closed_at]
```

Sets the closed time.

```ruby
    incident.last_failed_at = entry[:opened_at]
```

Sets `last_failed_at` to the opened time, as the recorder would.

```ruby
    incident.classified_at = entry[:closed_at]
```

Sets `classified_at` to the closed time: the owner classified it when it closed.

```ruby
    incident.cause = "kit"
```

Sets the cause to `kit`.

```ruby
    incident.human_minutes = entry[:human_minutes]
```

Sets the human minutes.

```ruby
    incident.note = entry[:note]
```

Sets the note.

```ruby
  end
```

`end` closes the block.

```ruby
end
```

`end` closes the loop.

### src/db/migrate/20261129180000_create_webhook_events.rb
<!-- sha: 8d74e02dde7b -->

A migration is a Ruby file that changes the database layout. The number in the name is the time it was made; Rails runs migrations in that order and remembers which ran. See [migrations](../02-rails.md).

```ruby
class CreateWebhookEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :webhook_events do |t|
      t.string :kit_event_id, null: false
      t.bigint :delivery_id
      t.string :event_type, null: false
      t.datetime :kit_created_at
      t.bigint :subscriber_id
      t.datetime :processed_at

      t.timestamps
    end

    add_index :webhook_events, :kit_event_id, unique: true
  end
end
```

`Migration[8.1]` pins the migration to the Rails 8.1 behaviour. `change` describes the forward step, and Rails works out how to undo it. `create_table` makes the table and an `id` primary key. Each `t.` line is a column. `null: false` means the column must have a value. `bigint` is a large integer, needed because Kit ids such as `4412206103` do not fit in 32 bits. `t.timestamps` adds `created_at` and `updated_at`. There is no email, name, fields, payload or raw body column: we keep ids, type and times only (CON-days-since-002 section 1, QA-07). `add_index ... unique: true` is the rule that two rows may not share a `kit_event_id`. The whole "an event is stored once" promise rests on it.

### src/db/schema.rb
<!-- sha: 86aee0d9749a -->

The current layout of the main database, written by Rails after a migration runs. It is the file Rails uses to build a fresh database (the test database is built from it). We never edit it by hand, and we commit it. Today it holds one table, `webhook_events`, with the columns from the migration above and the unique index `index_webhook_events_on_kit_event_id`. The Solid Queue, Cache and Cable tables live in their own schema files and databases.

Slice 4 change: Slice 4 adds the `check_runs` and `incidents` tables. Rails regenerates this file; do not edit it by hand.

Slice 3 change: the version line moves to `2026_12_01_100000` and a `milestones` table appears with `kit_connection_id`, `threshold`, `kit_subscriber_id`, `tagged_at` and the two timestamps. Its unique index on `kit_connection_id` and `threshold` is the guard the milestone detector relies on. The tables of the kit, queue and cache databases are in their own schema files, which this migration did not touch.

### src/db/migrate/20261130100000_create_check_runs.rb
<!-- sha: d787469eb965 -->

Creates the table `check_runs`: one row per run of one check. A migration is a Ruby class that changes the database. Rails runs each migration once and remembers it in `schema_migrations`. See [migrations](../02-rails.md).

```ruby
# One row per run of one check (AS section 4). Written only by RunCheckJob. No email, payload or raw body column:
# the evidence JSON holds ids, statuses and failing paths, masked by Evidence.mask before every save.
```

A comment: only `RunCheckJob` writes these rows. There is no email, payload or raw body column. The evidence is JSON of ids, statuses and paths, masked before every save.

```ruby
class CreateCheckRuns < ActiveRecord::Migration[8.1]
```

`CreateCheckRuns < ActiveRecord::Migration[8.1]` names the Rails version the migration was written for.

```ruby
  def change
```

`change` describes the change. Rails can undo a `change` by itself.

```ruby
    create_table :check_runs do |t|
```

`create_table :check_runs` starts the table. `t` is a builder for its columns. Rails adds an integer `id` primary key.

```ruby
      t.string :check_id, null: false
      t.string :status, null: false
      t.integer :duration_ms
```

The check id and status are text and must not be `NULL`.

```ruby
      t.json :evidence, null: false, default: {}
```

The time the check took in milliseconds. It may be empty.

```ruby
      t.datetime :ran_at, null: false
```

`t.json :evidence` is a JSON column (SQLite stores it as text). The default is an empty hash.

When the check ran.

```ruby
      t.timestamps
    end
```

`t.timestamps` adds `created_at` and `updated_at`.

`end` closes `create_table`.

```ruby
    add_index :check_runs, [ :check_id, :ran_at ]
```

`add_index` on the check id and run time makes "the latest runs of one check" fast.

```ruby
  end
end
```

The `end`s close the method and the class.

### src/db/migrate/20261130100100_create_incidents.rb
<!-- sha: 595100966367 -->

Creates the table `incidents`, with the partial unique index that is the final guard that a check never has two open incidents.

```ruby
# One row per failure (AS section 4, CON-days-since-003 section 2.1). The partial unique index is what makes
# "one open incident per check" true even when two writers race: SQLite refuses the second open row.
```

A comment: the partial unique index is what makes "one open incident per check" true even when two writers race. SQLite refuses the second open row.

```ruby
class CreateIncidents < ActiveRecord::Migration[8.1]
```

`CreateIncidents < ActiveRecord::Migration[8.1]`.

```ruby
  def change
    create_table :incidents do |t|
```

`change` and `create_table :incidents`.

```ruby
      t.string :check_id, null: false
      t.string :title, null: false
```

The check id and the public title: text, never empty.

```ruby
      t.json :evidence, null: false, default: {}
      t.text :note, null: false, default: ""
```

The evidence (JSON, default empty) and the note (text, default empty).

```ruby
      t.string :cause
```

`cause` has no `null: false`: an open incident has none yet.

```ruby
      t.datetime :opened_at, null: false
      t.datetime :closed_at
      t.datetime :last_failed_at, null: false
      t.datetime :classified_at
```

The dates. `opened_at` and `last_failed_at` are required. `closed_at` is empty while the incident is open, and `classified_at` is empty until the owner classifies it.

```ruby
      t.integer :human_minutes
```

`human_minutes` is a whole number the owner sets.

```ruby
      t.string :github_issue_url
```

`github_issue_url` is for the Slice 6 notifier.

```ruby
      t.boolean :found_while_building, null: false, default: false
```

`found_while_building` marks incidents the canary found while the app was still being built (the DIS-001 seed entry).

```ruby
      t.timestamps
```

`t.timestamps`.

```ruby
    end
```

`end` closes `create_table`.

```ruby
    add_index :incidents, :check_id, unique: true, where: "closed_at IS NULL", name: "index_incidents_one_open_per_check"
```

The partial unique index. `unique: true` with `where: "closed_at IS NULL"` means two rows with the same `check_id` are refused only while both are open. That is exactly the rule. `name:` gives the index a name we can refer to.

```ruby
    add_index :incidents, :opened_at
```

An ordinary index on `opened_at` for the list, which sorts by it.

```ruby
  end
end
```

The `end`s close the method and the class.

### src/db/kit_migrate/20261201090000_create_kit_connections.rb
<!-- sha: 5647db8b16f9 -->

The migration that makes the `kit_connections` table in the kit database. It lives in `db/kit_migrate/` (the `migrations_paths` of the `kit` entry in `database.yml`), so `db:migrate` runs it against the kit file only.

```ruby
# The one stored Kit connection (AS section 4, CON-days-since-003 section 2.4). The two token columns hold
# Active Record encrypted payloads, which is why they are text and not limited in length.
class CreateKitConnections < ActiveRecord::Migration[8.1]
  def change
    create_table :kit_connections do |t|
      t.bigint :kit_account_id, null: false
      t.text :access_token, null: false
      t.text :refresh_token, null: false
      t.datetime :expires_at, null: false
      t.string :status, null: false, default: "active"
      t.boolean :refresh_reuse_accepted
      t.integer :baseline_total, null: false

      t.timestamps
    end
    add_index :kit_connections, :kit_account_id, unique: true
  end
end
```

`create_table` builds the table: the Kit account id (a big integer with a unique index), the two token columns as `text` (an encrypted value is longer than the token), the expiry, the status (default `active`), the reuse flag (`null` means not tested yet), the baseline total and the two timestamps.

### src/db/kit_schema.rb
<!-- sha: e133d8aa303a -->

The table layout of the kit database, written by `db:migrate`. It is generated: never edit it by hand. `db:prepare` and the test setup load it when the kit file is new.

```ruby
# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_01_090000) do
  create_table "kit_connections", force: :cascade do |t|
    t.bigint "kit_account_id", null: false
    t.text "access_token", null: false
    t.text "refresh_token", null: false
    t.datetime "expires_at", null: false
    t.string "status", default: "active", null: false
    t.boolean "refresh_reuse_accepted"
    t.integer "baseline_total", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["kit_account_id"], name: "index_kit_connections_on_kit_account_id", unique: true
  end
end
```

The schema dump: one `create_table` for `kit_connections` with the same columns as the migration, and the version number of the last migration applied.

