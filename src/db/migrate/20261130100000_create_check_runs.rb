# One row per run of one check (AS section 4). Written only by RunCheckJob. No email, payload or raw body column:
# the evidence JSON holds ids, statuses and failing paths, masked by Evidence.mask before every save.
class CreateCheckRuns < ActiveRecord::Migration[8.1]
  def change
    create_table :check_runs do |t|
      t.string :check_id, null: false
      t.string :status, null: false
      t.integer :duration_ms
      t.json :evidence, null: false, default: {}
      t.datetime :ran_at, null: false

      t.timestamps
    end

    add_index :check_runs, [ :check_id, :ran_at ]
  end
end
