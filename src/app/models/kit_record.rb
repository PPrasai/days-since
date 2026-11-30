# Base class for the tables that live in the kit database file (storage/<env>_kit.sqlite3). Today that is only
# KitConnection. A separate file means a token refresh can hold SQLite's one write lock while it waits for Kit,
# and nothing else (webhook inserts, the queue, incidents) ever waits for it.
class KitRecord < ApplicationRecord
  self.abstract_class = true

  connects_to database: { writing: :kit, reading: :kit }
end
