require "rails_helper"

# CON-001 section 1.2 and invariants I-05 to I-07, QA-05 (refresh before expiry), AC-012 (the invalid_grant half) and
# AC-013 (the property). Kit is WebMock only. Every token is a short fake string; the real fixtures only give the shape,
# because every token in them is the same redacted placeholder (kit_oauth_body sets distinct values).
RSpec.describe Kit::TokenManager do
  include_context "fake kit env"

  let(:now) { Time.utc(2026, 12, 1, 9, 0, 0) }

  before { travel_to(now) }

  def refresh_response(expires_in: nil, access: "access-new-1", refresh: "refresh-new-1")
    oauth_response(kit_oauth_body("oauth_token.refresh", access: access, refresh: refresh, **{ expires_in: expires_in }.compact))
  end

  def probe_response(access: "access-new-2", refresh: "refresh-new-2")
    oauth_response(kit_oauth_body("oauth_token.refresh_reused", access: access, refresh: refresh))
  end

  def kit_calls = a_request(:any, /.*/)

  describe "QA-05: refresh before expiry" do
    it "refreshes with the stored refresh token when 23 hours are left, and stores both new tokens" do
      row = make_connection(expires_at: now + 23.hours)
      posts = stub_token_url(refresh_response, invalid_grant_response)

      token = described_class.fresh_token

      expect(token).to eq("access-new-1")
      expect(posts.first).to include("grant_type" => "refresh_token", "refresh_token" => "refresh-old")
      row.reload
      expect([ row.access_token, row.refresh_token ]).to eq([ "access-new-1", "refresh-new-1" ])
      expect(row.expires_at).to be_within(1.second).of(now + 172_800)
    end

    it "makes no Kit request and returns the stored token with 24 hours and 1 second left" do
      make_connection(expires_at: now + 24.hours + 1.second)

      expect(described_class.fresh_token).to eq("access-old")
      expect(kit_calls).not_to have_been_made
    end

    it "does not refresh with exactly 24 hours left, and does refresh with 1 second less" do
      make_connection(expires_at: now + 24.hours)
      expect(described_class.fresh_token).to eq("access-old")
      expect(kit_calls).not_to have_been_made

      KitConnection.update_all(expires_at: now + 24.hours - 1.second)
      stub_token_url(refresh_response, invalid_grant_response)
      expect(described_class.fresh_token).to eq("access-new-1")
    end

    it "refreshes a token that has already expired" do
      make_connection(expires_at: now - 5.hours)
      stub_token_url(refresh_response, invalid_grant_response)

      expect(described_class.fresh_token).to eq("access-new-1")
    end

    it "raises Kit::NotConnected with no connection, without a Kit call, for fresh_token and refresh!" do
      expect { described_class.fresh_token }.to raise_error(Kit::NotConnected)
      expect { described_class.refresh! }.to raise_error(Kit::NotConnected)
      expect(kit_calls).not_to have_been_made
    end

    it "refreshes with refresh! even when the token is fresh, and returns the connection" do
      make_connection(expires_at: now + 40.hours)
      stub_token_url(refresh_response, invalid_grant_response)

      expect(described_class.refresh!).to have_attributes(access_token: "access-new-1", status: "active")
    end
  end

  describe "AC-013: the refresh rule holds for every expiry (property)", :property do
    it "calls Kit if and only if fewer than 24 hours are left, and stores now plus the expires_in Kit sent" do
      rng = Random.new(1)
      expires_ins = [ 172_799, 172_800, 7_200, 86_400 ]
      fixed = [ 0, 1, 86_399, 86_400, 86_401, 72 * 3600 ]
      offsets = fixed + Array.new(200) { rng.rand(0..(72 * 3600)) }

      offsets.each do |offset|
        KitConnection.delete_all
        WebMock.reset!
        WebMock.disable_net_connect!
        expires_in = expires_ins.sample(random: rng)
        row = make_connection(expires_at: now + offset)
        before_update = row.reload.updated_at
        posts = stub_token_url(refresh_response(expires_in: expires_in), invalid_grant_response)

        token = described_class.fresh_token
        row.reload

        if offset < 86_400
          expect(posts.size).to eq(2), "offset #{offset}: one refresh and one probe"
          expect([ token, row.access_token, row.refresh_token ]).to eq([ "access-new-1", "access-new-1", "refresh-new-1" ]), "offset #{offset}"
          expect(row.expires_at).to be_within(1.second).of(now + expires_in), "offset #{offset} expires_in #{expires_in}"
        else
          expect(posts).to be_empty, "offset #{offset}: no Kit call"
          expect([ token, row.access_token, row.refresh_token, row.updated_at ]).to eq([ "access-old", "access-old", "refresh-old", before_update ]), "offset #{offset}"
        end
      end
    end
  end

  describe "the refresh reuse probe (CON-001 section 1.2, DIS-001)" do
    let!(:row) { make_connection(expires_at: now + 2.hours) }

    it "sends the refresh token just spent a second time after the first call finished, and stores the probe's pair (refresh reuse accepted)" do
      posts = stub_token_url(refresh_response, probe_response)

      described_class.fresh_token

      expect(posts.size).to eq(2)
      expect(posts.map { |post| post["refresh_token"] }).to eq([ "refresh-old", "refresh-old" ])
      row.reload
      expect([ row.access_token, row.refresh_token, row.refresh_reuse_accepted ]).to eq([ "access-new-2", "refresh-new-2", true ])
      expect(row.expires_at).to be_within(1.second).of(now + 172_799)
    end

    it "keeps the first pair and records refresh reuse refused when the probe answers invalid_grant, without marking the connection lost" do
      stub_token_url(refresh_response, invalid_grant_response)

      described_class.fresh_token

      row.reload
      expect([ row.access_token, row.refresh_token, row.refresh_reuse_accepted, row.status ]).to eq([ "access-new-1", "refresh-new-1", false, "active" ])
    end

    it "keeps the first pair and the old flag, raises nothing and logs no secret when the probe fails (refresh reuse not observed)" do
      row.update!(refresh_reuse_accepted: true)
      failures = {
        "503" => -> { stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(refresh_response).then.to_return(status: 503, body: "") },
        "429" => -> { stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(refresh_response).then.to_return(status: 429, body: "") },
        "timeout" => -> { stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(refresh_response).then.to_timeout },
        "drift" => -> { stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(refresh_response).then.to_return(oauth_response(kit_oauth_body.merge("expires_in" => "x"))) }
      }
      failures.each do |label, arrange|
        row.update!(access_token: "access-old", refresh_token: "refresh-old", expires_at: now + 2.hours)
        WebMock.reset!
        arrange.call

        log = captured_log { expect(described_class.fresh_token).to eq("access-new-1") }

        row.reload
        expect([ row.refresh_token, row.refresh_reuse_accepted ]).to eq([ "refresh-new-1", true ]), label
        expect(log).to include("kit refresh reuse probe not observed"), label
        expect(log).not_to include(*KitOauthHelpers::FAKE_VALUES), label
      end
    end

    it "never probes when no refresh happened, and never when the first refresh failed" do
      row.update!(expires_at: now + 30.hours)
      expect(described_class.fresh_token).to eq("access-old")
      expect(kit_calls).not_to have_been_made

      row.update!(expires_at: now + 2.hours)
      posts = stub_token_url({ status: 503, body: "" })
      expect { described_class.fresh_token }.to raise_error(Kit::Unavailable)
      expect(posts.size).to eq(1)
    end
  end

  describe "invalid_grant on the real refresh (I-07, AC-012)" do
    let!(:row) { make_connection(expires_at: now + 2.hours) }

    it "invalid_grant raises Kit::InvalidGrant, leaves the connection lost after the call returns, keeps both tokens, and sends exactly one request" do
      posts = stub_token_url(invalid_grant_response)

      expect { described_class.fresh_token }.to raise_error(Kit::InvalidGrant, kit_body("oauth_token.invalid_grant").fetch("error_description"))

      row.reload
      expect([ row.status, row.access_token, row.refresh_token ]).to eq([ "lost", "access-old", "refresh-old" ])
      expect(posts.size).to eq(1)
    end

    it "invalid_grant makes fresh_token and refresh! raise Kit::ConnectionLost with no Kit call until the owner connects again" do
      stub_token_url(invalid_grant_response)
      expect { described_class.refresh! }.to raise_error(Kit::InvalidGrant)
      WebMock.reset_executed_requests!

      expect { described_class.fresh_token }.to raise_error(Kit::ConnectionLost)
      expect { described_class.refresh! }.to raise_error(Kit::ConnectionLost)
      expect(kit_calls).not_to have_been_made
      expect(row.reload.status).to eq("lost")
    end

    it "invalid_grant on a token that is not due yet is not seen: nothing is sent, so nothing is lost" do
      row.update!(expires_at: now + 40.hours)

      expect(described_class.fresh_token).to eq("access-old")
      expect(row.reload.status).to eq("active")
    end
  end

  # AC-012, the incident half (T6): once the connection is lost, token_health fails every hour and opens ONE incident.
  # The description says invalid_grant on purpose, because the acceptance step selects examples with -e invalid_grant.
  describe "invalid_grant seen by token_health (AC-012, T6)" do
    it "invalid_grant makes two token_health runs fail with one open incident, status lost in the evidence, and no token stored anywhere" do
      make_connection(expires_at: now + 2.hours)
      stub_token_url(invalid_grant_response)

      2.times { RunCheckJob.perform_now("token_health") }

      expect(CheckRun.where(check_id: "token_health").pluck(:status)).to eq(%w[fail fail])
      incident = Incident.open_now.sole
      expect(incident.check_id).to eq("token_health")
      expect(CheckRun.first.evidence).to include("status" => "lost")
      stored = [ CheckRun.pluck(:evidence), Incident.pluck(:title, :note, :evidence) ].to_json
      expect(stored).not_to include(*KitOauthHelpers::FAKE_VALUES, "provided authorization grant")
    end
  end

  # AC-013 (CAP-002 review resolution 19): the check may cause a refresh only through fresh_token, which refreshes when
  # fewer than 24 hours are left. It must never call refresh!, which spends the token whether or not it is due.
  describe "who may refresh (AC-013)" do
    it "token_health calls fresh_token and never refresh!" do
      make_connection(expires_at: now + 30.hours)
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 200, body: kit_body("account_get").to_json)
      allow(described_class).to receive(:fresh_token).and_call_original
      allow(described_class).to receive(:refresh!).and_call_original

      RunCheckJob.perform_now("token_health")

      expect(described_class).to have_received(:fresh_token).once
      expect(described_class).not_to have_received(:refresh!)
    end
  end

  describe "other refresh failures leave the stored pair and the status alone" do
    let!(:row) { make_connection(expires_at: now + 2.hours) }

    def untouched!
      row.reload
      expect([ row.access_token, row.refresh_token, row.status, row.refresh_reuse_accepted ]).to eq([ "access-old", "refresh-old", "active", nil ])
      expect(row.expires_at).to be_within(1.second).of(now + 2.hours)
    end

    it "raises the typed error for 401 (the real 401 body, built for this URL), 429, 5xx, a timeout and a shape drift, with no probe" do
      cases = {
        Kit::Unauthorized => { status: 401, body: kit_body("account_get.401").to_json },
        Kit::RateLimited => { status: 429, body: "", headers: { "Retry-After" => "42" } },
        Kit::Unavailable => { status: 502, body: "" },
        Kit::ShapeDrift => oauth_response(kit_oauth_body.merge("expires_in" => "172800"))
      }
      cases.each do |error_class, response|
        WebMock.reset!
        posts = stub_token_url(response)

        expect { described_class.fresh_token }.to raise_error(error_class) { |e| expect(e.retry_after).to eq(42) if e.respond_to?(:retry_after) }
        expect(posts.size).to eq(1)
        untouched!
      end

      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_timeout
      expect { described_class.fresh_token }.to raise_error(Kit::Unavailable)
      untouched!
    end
  end

  describe "connect!(code:)" do
    let(:account_url) { KitOauthHelpers::ACCOUNT_URL }
    let(:total_url) { KitOauthHelpers::TOTAL_URL }

    def stub_connect(account_id: nil, total_status: 200)
      stub_token_url(oauth_response(kit_oauth_body("oauth_token", access: "access-new-1", refresh: "refresh-new-1")))
      account = kit_body("account_get").deep_dup
      account["account"]["id"] = account_id if account_id
      stub_request(:get, account_url).with(headers: { "Authorization" => "Bearer access-new-1" }).to_return(status: 200, body: account.to_json)
      stub_request(:get, total_url).to_return(status: total_status, body: kit_body("subscribers_list.total_count").to_json)
    end

    it "stores the account id (account.id, not user.id), the baseline total 2, the new tokens and now plus expires_in" do
      stub_connect

      connection = described_class.connect!(code: "abc-code-123")

      expect(connection.reload).to have_attributes(
        kit_account_id: 3_026_017, baseline_total: 2, status: "active", access_token: "access-new-1", refresh_token: "refresh-new-1"
      )
      expect(connection.expires_at).to be_within(1.second).of(now + 172_799)
      expect(KitConnection.count).to eq(1)
    end

    it "stores nothing when the account call fails, and nothing when the total call fails" do
      stub_connect
      stub_request(:get, account_url).to_return(status: 401, body: kit_body("account_get.401").to_json)
      expect { described_class.connect!(code: "abc-code-123") }.to raise_error(Kit::Unauthorized)

      stub_request(:get, account_url).to_return(status: 200, body: kit_body("account_get").to_json)
      stub_request(:get, total_url).to_return(status: 503, body: "")
      expect { described_class.connect!(code: "abc-code-123") }.to raise_error(Kit::Unavailable)

      expect(KitConnection.count).to eq(0)
    end

    it "heals a lost connection of the same account and keeps its baseline total" do
      row = make_connection(status: "lost", baseline_total: 150)
      stub_connect

      described_class.connect!(code: "abc-code-123")

      expect(KitConnection.count).to eq(1)
      expect(row.reload).to have_attributes(status: "active", baseline_total: 150, access_token: "access-new-1")
    end

    it "adds a row for a different account, marks the other rows lost, and makes the new one current" do
      old = make_connection(baseline_total: 150)
      stub_connect(account_id: 42)

      fresh = described_class.connect!(code: "abc-code-123")

      expect(KitConnection.count).to eq(2)
      expect([ old.reload.status, fresh.status, fresh.baseline_total ]).to eq([ "lost", "active", 2 ])
      expect(KitConnection.current).to eq(fresh)
    end
  end

  describe "connect_from_env!(refresh_token:)" do
    def stub_connect_calls
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 200, body: kit_body("account_get").to_json)
      stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 200, body: kit_body("subscribers_list.total_count").to_json)
    end

    def connect_env
      described_class.connect_from_env!(refresh_token: "refresh-env", access_token: "access-env")
    end

    it "reads the account and the total with the .env access token first, then refreshes once, probes, and stores the probe's pair" do
      posts = stub_token_url(refresh_response, probe_response)
      stub_connect_calls

      connection, created = connect_env

      expect(created).to be(true)
      expect(a_request(:get, KitOauthHelpers::ACCOUNT_URL).with(headers: { "Authorization" => "Bearer access-env" })).to have_been_made.once
      expect(posts.map { |post| post["refresh_token"] }).to eq([ "refresh-env", "refresh-env" ])
      expect(connection.reload).to have_attributes(kit_account_id: 3_026_017, access_token: "access-new-2", refresh_reuse_accepted: true, baseline_total: 2)
      expect(connection.expires_at).to be_within(1.second).of(now + 172_799)
    end

    it "spends nothing when the account call fails (a stale access token, a 5xx): no token post, no row" do
      posts = stub_token_url(refresh_response, probe_response)
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 401, body: kit_body("account_get.401").to_json)

      expect { connect_env }.to raise_error(Kit::Unauthorized)
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 503, body: "")
      expect { connect_env }.to raise_error(Kit::Unavailable)

      expect(posts).to be_empty
      expect(KitConnection.count).to eq(0)
    end

    it "spends nothing when the total call fails" do
      posts = stub_token_url(refresh_response, probe_response)
      stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 200, body: kit_body("account_get").to_json)
      stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 429, headers: { "Retry-After" => "5" }, body: "")

      expect { connect_env }.to raise_error(Kit::RateLimited)

      expect(posts).to be_empty
      expect(KitConnection.count).to eq(0)
    end

    it "still stores the new pair when the probe fails after the refresh was spent" do
      stub_token_url(refresh_response)
      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return(oauth_response(kit_oauth_body("oauth_token.refresh")), { status: 503, body: "" })
      stub_connect_calls

      connection, = connect_env

      expect(connection.reload).to have_attributes(access_token: "access-new-1", refresh_reuse_accepted: nil)
    end

    it "changes nothing and sends nothing when a connection already exists" do
      row = make_connection

      connection, created = connect_env

      expect([ created, connection ]).to eq([ false, row ])
      expect(kit_calls).not_to have_been_made
    end

    it "creates no row when the refresh token is dead (invalid_grant)" do
      stub_token_url(invalid_grant_response)
      stub_connect_calls

      expect { connect_env }.to raise_error(Kit::InvalidGrant)
      expect(KitConnection.count).to eq(0)
    end
  end

  describe "no secret in the log (new 24)" do
    it "writes no token, client secret or code to the log during a refresh, a lost connection and a connect" do
      make_connection(expires_at: now + 2.hours)
      stub_token_url(refresh_response, probe_response)

      log = captured_log do
        described_class.fresh_token
        KitConnection.update_all(expires_at: now + 1.hour)
        stub_token_url(invalid_grant_response)
        expect { described_class.fresh_token }.to raise_error(Kit::InvalidGrant)
        KitConnection.delete_all
        stub_token_url(oauth_response(kit_oauth_body("oauth_token")))
        stub_request(:get, KitOauthHelpers::ACCOUNT_URL).to_return(status: 200, body: kit_body("account_get").to_json)
        stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 200, body: kit_body("subscribers_list.total_count").to_json)
        described_class.connect!(code: "abc-code-123")
      end

      expect(log).to include("POST /v4/oauth/token")
      expect(log).not_to include(*KitOauthHelpers::FAKE_VALUES, "abc-code-123", "fake-client-id")
    end
  end

  describe "timeout safety (new 32)" do
    it "stores Kit's new pair even when a Timeout::Error arrives right after Kit's answer" do
      row = make_connection(expires_at: now + 2.hours)
      stub_token_url(refresh_response, invalid_grant_response)
      worker = Thread.current
      allow_any_instance_of(KitConnection).to receive(:update!).and_wrap_original do |original, *args, **options|
        Thread.new { worker.raise(Timeout::Error, "late timeout") }.join # lands while the answer is being stored
        original.call(*args, **options)
      end

      expect { described_class.fresh_token }.to raise_error(Timeout::Error, "late timeout")

      # The detached thread finishes the commit on its own; give it a moment instead of racing it.
      50.times { break if row.reload.refresh_token == "refresh-new-1"; sleep 0.02 }
      expect(row.reload.refresh_token).to eq("refresh-new-1")
    end

    it "lets the detached probe finish and record its answer when a Timeout interrupts the caller during the probe call" do
      row = make_connection(expires_at: now + 2.hours)
      calls = 0
      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return do
        calls += 1
        sleep 2 if calls == 2
        refresh_response
      end

      expect { Timeout.timeout(0.6) { described_class.fresh_token } }.to raise_error(Timeout::Error)

      200.times { break if row.reload.refresh_reuse_accepted; sleep 0.02 } # the thread ends on its own after Kit's 200
      expect(row.reload).to have_attributes(refresh_token: "refresh-new-1", refresh_reuse_accepted: true, status: "active")
    end
  end

  describe "timeout safety of the probe (amendment 22, step B)" do
    it "stores the probe's pair even when a Timeout::Error arrives right after the probe's 200" do
      row = make_connection(expires_at: now + 2.hours)
      stub_token_url(refresh_response, probe_response)
      worker = Thread.current
      allow_any_instance_of(KitConnection).to receive(:update!).and_wrap_original do |original, *args, **options|
        # the first update! is step A's store; the second is the probe's store, where the Timeout lands
        Thread.new { worker.raise(Timeout::Error, "late timeout") }.join if options[:refresh_reuse_accepted] == true
        original.call(*args, **options)
      end

      expect { described_class.fresh_token }.to raise_error(Timeout::Error, "late timeout")

      50.times { break if row.reload.refresh_token == "refresh-new-2"; sleep 0.02 }
      expect(row.reload).to have_attributes(refresh_token: "refresh-new-2", refresh_reuse_accepted: true)
    end
  end

  # Transactional tests share one connection and never commit, so threads need them off. Cleanup is by hand.
  describe "single flight (I-05, CON-001 section 1.2)" do
    self.use_transactional_tests = false

    after do
      KitConnection.delete_all
      WebhookEvent.delete_all
    end

    def in_thread(&block)
      Thread.new do
        block.call
      ensure
        ActiveRecord::Base.connection_handler.clear_active_connections!(:all)
      end
    end

    def double_refresh?(posts) = posts.size > 2 # one cycle is one refresh and one probe

    it "makes one refresh cycle for two callers at the same time, 10 times in a row, and both get the new token" do
      10.times do
        KitConnection.delete_all
        WebMock.reset!
        make_connection(expires_at: now + 2.hours)
        posts = stub_token_url(refresh_response, invalid_grant_response, delay: 0.05)

        tokens = Array.new(2) { in_thread { described_class.fresh_token } }.map(&:value)

        expect(posts.size).to eq(2)
        expect(posts.map { |post| post["refresh_token"] }).to eq([ "refresh-old", "refresh-old" ])
        expect(tokens).to eq([ "access-new-1", "access-new-1" ])
        expect(KitConnection.first.refresh_token).to eq("refresh-new-1")
      end
    end

    it "sends no request for a caller that waited for the lock and then found the row fresh" do
      make_connection(expires_at: now + 2.hours)
      entered = Queue.new
      posts = []
      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return do |request|
        posts << JSON.parse(request.body)
        entered << true
        sleep 0.3
        posts.size == 1 ? refresh_response : invalid_grant_response
      end

      first = in_thread { described_class.fresh_token }
      entered.pop
      second = in_thread { described_class.fresh_token } # the row is still due: it waits for the write lock

      expect([ first.value, second.value ]).to eq([ "access-new-1", "access-new-1" ])
      expect(posts.size).to eq(2)
    end

    it "would double-spend without the lock: a naive variant that reads first, outside a transaction, is caught by double_refresh?" do
      make_connection(expires_at: now + 2.hours)
      posts = stub_token_url(refresh_response, invalid_grant_response, delay: 0.05)
      naive = lambda do
        current = KitConnection.current
        sleep 0.03 # both threads have read the old pair before either one writes
        begin
          body = Kit::OAuth.new.refresh(refresh_token: current.refresh_token)
          current.update!(access_token: body["access_token"], refresh_token: body["refresh_token"])
          Kit::OAuth.new.refresh_again(refresh_token: current.refresh_token)
        rescue Kit::InvalidGrant
          nil # Kit already burned this token
        end
      end

      Array.new(2) { in_thread(&naive) }.each(&:value)

      expect(double_refresh?(posts)).to be(true)
    end

    it "keeps the write lock off the main database: a webhook insert during a 0.5 s refresh takes under 200 ms, with no open transaction there" do
      make_connection(expires_at: now + 2.hours)
      entered = Queue.new
      open_transactions = []
      stub_request(:post, KitOauthHelpers::TOKEN_URL).to_return do
        open_transactions << ActiveRecord::Base.connection.open_transactions
        entered << true
        sleep 0.5 if open_transactions.size == 1
        refresh_response
      end

      refresher = in_thread { described_class.fresh_token }
      entered.pop
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      inserted = in_thread { WebhookEvent.create!(kit_event_id: "ev-single-flight", event_type: "subscriber.created") }.value
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      refresher.value

      expect(inserted).to be_persisted
      expect(elapsed).to be < 0.2
      expect(open_transactions.first).to eq(0)
    end
  end
end
