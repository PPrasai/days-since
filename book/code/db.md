# db/

Database schema files and seeds.

### src/db/cable_schema.rb
<!-- sha: e856992621c4 -->

The table layout for Solid Cable's database. `db:prepare` loads it in production. Generated.

### src/db/cache_schema.rb
<!-- sha: 31d601250341 -->

The table layout for Solid Cache's database. Generated.

### src/db/queue_schema.rb
<!-- sha: f3e108265d3b -->

The table layout for Solid Queue's database: jobs, claimed executions, failed executions, processes and more. `db:prepare` loads it when the `queue` database is new, which is how our dev queue database gets its tables.

### src/db/seeds.rb
<!-- sha: 4f24f361a5a8 -->

A file for starting data. It is empty, apart from comments. Slice 4 adds the first two incidents here.

