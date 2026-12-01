# One row per milestone threshold reached on one Kit connection (AS section 4). Written by Milestones::Detector, which
# relies on the unique index below as its only guard against two events recording the same milestone. There is no
# foreign key on kit_connection_id: kit_connections lives in the kit database file, and a foreign key cannot cross two
# SQLite files. No email, name or payload column: only ids, the threshold and times.
class CreateMilestones < ActiveRecord::Migration[8.1]
  def change
    create_table :milestones do |t|
      t.bigint :kit_connection_id, null: false
      t.integer :threshold, null: false
      t.bigint :kit_subscriber_id, null: false
      t.datetime :tagged_at

      t.timestamps
    end

    add_index :milestones, [ :kit_connection_id, :threshold ], unique: true
  end
end
