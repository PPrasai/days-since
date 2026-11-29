require "rails_helper"
require "open3"
require "json"

# SPEC section 5.4: Solid Queue runs inside Puma in development, on its own SQLite file, so jobs work under init.sh.
RSpec.describe "Development queue setup" do
  it "gives development its own queue database with the queue migrations path" do
    queue = ActiveRecord::Base.configurations.configs_for(env_name: "development", name: "queue")

    expect(queue).not_to be_nil
    expect(queue.database).to eq("storage/development_queue.sqlite3")
    expect(queue.migrations_paths).to eq("db/queue_migrate")
  end

  it "uses the Solid Queue adapter and its queue database in development" do
    code = "puts({ adapter: Rails.application.config.active_job.queue_adapter, connects_to: Rails.application.config.solid_queue.connects_to }.to_json)"
    out, err, status = Open3.capture3({ "RAILS_ENV" => "development" }, "bin/rails", "runner", code, chdir: Rails.root.to_s)

    expect(status).to be_success, err
    settings = JSON.parse(out.lines.last)
    expect(settings["adapter"]).to eq("solid_queue")
    expect(settings["connects_to"]).to eq({ "database" => { "writing" => "queue" } })
  end

  it "uses the :test adapter under test, so specs never run a real queue" do
    expect(Rails.application.config.active_job.queue_adapter).to eq(:test)
  end

  describe "config/puma.rb plugin condition" do
    # Records the DSL calls puma.rb makes, so we run the real file without starting Puma.
    let(:recorder_class) do
      Class.new do
        attr_reader :calls

        def initialize = @calls = []

        def method_missing(name, *args) = @calls << [ name, *args ]

        def respond_to_missing?(*) = true
      end
    end

    def plugins_for(env)
      saved = ENV.to_h.slice("RAILS_ENV", "SOLID_QUEUE_IN_PUMA")
      %w[RAILS_ENV SOLID_QUEUE_IN_PUMA].each { |key| ENV.delete(key) }
      env.each { |key, value| ENV[key] = value }
      recorder = recorder_class.new
      recorder.instance_eval(Rails.root.join("config/puma.rb").read, "config/puma.rb")
      recorder.calls.select { |name, *| name == :plugin }.map { |_, plugin| plugin }
    ensure
      %w[RAILS_ENV SOLID_QUEUE_IN_PUMA].each { |key| ENV.delete(key) }
      saved.each { |key, value| ENV[key] = value }
    end

    it "loads the solid_queue plugin in development without any flag" do
      expect(plugins_for("RAILS_ENV" => "development")).to include(:solid_queue)
    end

    it "loads the solid_queue plugin when RAILS_ENV is not set at all (the Rails default is development)" do
      expect(plugins_for({})).to include(:solid_queue)
    end

    it "loads the solid_queue plugin in production when SOLID_QUEUE_IN_PUMA is set" do
      expect(plugins_for("RAILS_ENV" => "production", "SOLID_QUEUE_IN_PUMA" => "1")).to include(:solid_queue)
    end

    it "does not load it in production when the flag is anything but 1" do
      expect(plugins_for("RAILS_ENV" => "production", "SOLID_QUEUE_IN_PUMA" => "0")).not_to include(:solid_queue)
      expect(plugins_for("RAILS_ENV" => "production", "SOLID_QUEUE_IN_PUMA" => "")).not_to include(:solid_queue)
    end

    it "does not load it in production without the flag" do
      expect(plugins_for("RAILS_ENV" => "production")).not_to include(:solid_queue)
    end
  end
end
