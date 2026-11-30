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
