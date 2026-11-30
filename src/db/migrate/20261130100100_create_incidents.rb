# One row per failure (AS section 4, CON-days-since-003 section 2.1). The partial unique index is what makes
# "one open incident per check" true even when two writers race: SQLite refuses the second open row.
class CreateIncidents < ActiveRecord::Migration[8.1]
  def change
    create_table :incidents do |t|
      t.string :check_id, null: false
      t.string :title, null: false
      t.json :evidence, null: false, default: {}
      t.text :note, null: false, default: ""
      t.string :cause
      t.datetime :opened_at, null: false
      t.datetime :closed_at
      t.datetime :last_failed_at, null: false
      t.datetime :classified_at
      t.integer :human_minutes
      t.string :github_issue_url
      t.boolean :found_while_building, null: false, default: false

      t.timestamps
    end

    add_index :incidents, :check_id, unique: true, where: "closed_at IS NULL", name: "index_incidents_one_open_per_check"
    add_index :incidents, :opened_at
  end
end
