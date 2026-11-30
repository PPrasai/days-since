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
