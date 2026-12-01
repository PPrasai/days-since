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

ActiveRecord::Schema[8.1].define(version: 2026_12_01_100000) do
  create_table "check_runs", force: :cascade do |t|
    t.string "check_id", null: false
    t.string "status", null: false
    t.integer "duration_ms"
    t.json "evidence", default: {}, null: false
    t.datetime "ran_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["check_id", "ran_at"], name: "index_check_runs_on_check_id_and_ran_at"
  end

  create_table "incidents", force: :cascade do |t|
    t.string "check_id", null: false
    t.string "title", null: false
    t.json "evidence", default: {}, null: false
    t.text "note", default: "", null: false
    t.string "cause"
    t.datetime "opened_at", null: false
    t.datetime "closed_at"
    t.datetime "last_failed_at", null: false
    t.datetime "classified_at"
    t.integer "human_minutes"
    t.string "github_issue_url"
    t.boolean "found_while_building", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["check_id"], name: "index_incidents_one_open_per_check", unique: true, where: "closed_at IS NULL"
    t.index ["opened_at"], name: "index_incidents_on_opened_at"
  end

  create_table "milestones", force: :cascade do |t|
    t.bigint "kit_connection_id", null: false
    t.integer "threshold", null: false
    t.bigint "kit_subscriber_id", null: false
    t.datetime "tagged_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["kit_connection_id", "threshold"], name: "index_milestones_on_kit_connection_id_and_threshold", unique: true
  end

  create_table "webhook_events", force: :cascade do |t|
    t.string "kit_event_id", null: false
    t.bigint "delivery_id"
    t.string "event_type", null: false
    t.datetime "kit_created_at"
    t.bigint "subscriber_id"
    t.datetime "processed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["kit_event_id"], name: "index_webhook_events_on_kit_event_id", unique: true
  end
end
