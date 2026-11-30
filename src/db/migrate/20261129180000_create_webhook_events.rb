class CreateWebhookEvents < ActiveRecord::Migration[8.1]
  def change
    # One row per Kit event id. Ids, type and timestamps only: no email, name, fields or payload (CON-days-since-002 section 1).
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
