require "rails_helper"

# CON-001 I-08: the tokens are never in the database as plain text. Plus the validations and the "current" rule.
RSpec.describe KitConnection do
  let(:access) { "ACCESS-PLAINTEXT-MARKER-1" }
  let(:refresh) { "REFRESH-PLAINTEXT-MARKER-2" }
  let(:markers) { [ access, refresh ] }

  def build(**attributes)
    described_class.new({ kit_account_id: 3_026_017, access_token: access, refresh_token: refresh, expires_at: 2.days.from_now, baseline_total: 2 }.merge(attributes))
  end

  # Reads every row of a table straight from SQLite, so Active Record's decryption is out of the way, and names each
  # column that holds one of the markers as plain text. This is the detector for I-08.
  def plaintext_columns(table, connection: KitRecord.connection)
    connection.select_all("SELECT * FROM #{table}").flat_map do |row|
      row.select { |_column, value| markers.any? { |marker| value.to_s.include?(marker) } }.keys
    end.uniq
  end

  describe "encryption at rest (I-08)" do
    it "stores both tokens as encrypted payloads, and reads the plain text back through the model" do
      row = build.tap(&:save!)

      %w[access_token refresh_token].each do |column|
        raw = KitRecord.connection.select_value("SELECT #{column} FROM kit_connections WHERE id = #{row.id}")
        expect(raw).not_to include(*markers)
        expect(JSON.parse(raw)).to include("p", "h") # an Active Record encrypted payload: p is the data, h the headers
      end
      expect(row.reload.access_token).to eq(access)
      expect(row.refresh_token).to eq(refresh)
      expect(plaintext_columns("kit_connections")).to eq([])
      expect(KitRecord.connection.select_all("SELECT * FROM kit_connections").to_a.to_json).not_to include(*markers)
    end

    it "uses a different ciphertext each time (not deterministic)" do
      first = build.tap(&:save!)
      second = build(kit_account_id: 1, access_token: access).tap(&:save!)

      raw = ->(id) { KitRecord.connection.select_value("SELECT access_token FROM kit_connections WHERE id = #{id}") }
      expect(raw.call(first.id)).not_to eq(raw.call(second.id))
    end

    it "notices plain text in a shadow table without encryption (the detector itself works)" do
      KitRecord.connection.create_table(:kit_shadow, temporary: true) { |t| t.text :access_token }
      KitRecord.connection.execute("INSERT INTO kit_shadow (access_token) VALUES ('#{access}')")

      expect(plaintext_columns("kit_shadow")).to eq([ "access_token" ])
    end

    it "refuses to read a plain text value from the column: unencrypted data is not supported" do
      build.save!
      KitRecord.connection.execute("UPDATE kit_connections SET access_token = '#{access}'")

      expect { described_class.first.access_token }.to raise_error(ActiveRecord::Encryption::Errors::Decryption)
    end

    it "hides both tokens from inspect, and the filter list names them" do
      row = build.tap(&:save!)

      expect(row.inspect).not_to include(*markers)
      expect(described_class.filter_attributes).to include(:access_token, :refresh_token)
    end

    # Transactional tests share one connection and never commit, so the raw file only holds the row when they are off.
    describe "in the SQLite file" do
      self.use_transactional_tests = false
      after { described_class.delete_all }

      it "has the plain token in neither the database file nor its write-ahead log, after a checkpoint" do
        build.save!
        KitRecord.connection.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        base = KitRecord.connection_db_config.database

        files = [ base, "#{base}-wal" ].select { |path| File.exist?(path) }
        expect(files).to include(base)
        files.each { |path| expect(File.binread(path)).not_to include(*markers) }
        expect(File.binread(base)).to include("kit_connections") # the scan looked at the right file
      end
    end
  end

  describe "validations" do
    it "accepts active and lost, and nothing else" do
      expect(build(status: "active")).to be_valid
      expect(build(status: "lost")).to be_valid
      expect(build(status: "paused")).not_to be_valid
    end

    it "needs kit_account_id (unique), expires_at and baseline_total" do
      build.save!

      expect(build).not_to be_valid # same account id
      expect(build(kit_account_id: 7, expires_at: nil)).not_to be_valid
      expect(build(kit_account_id: 7, baseline_total: nil)).not_to be_valid
      expect(build(kit_account_id: 7, baseline_total: -1)).not_to be_valid
      expect(build(kit_account_id: 7)).to be_valid
    end

    it "defaults to active, with refresh_reuse_accepted not yet observed" do
      row = build.tap(&:save!).reload

      expect([ row.status, row.refresh_reuse_accepted ]).to eq([ "active", nil ])
    end
  end

  describe ".current" do
    it "is nil with no rows, the active row when there is one, else the row touched last" do
      expect(described_class.current).to be_nil

      older = build(kit_account_id: 1, status: "lost").tap(&:save!)
      newer = build(kit_account_id: 2, status: "lost").tap(&:save!)
      expect(described_class.current).to eq(newer)

      older.update!(status: "active")
      expect(described_class.current).to eq(older)
    end
  end
end
