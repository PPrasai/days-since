# Reads the real Kit captures from fixtures/external/kit/ (locked; never edit them).
# Where the folder is: FIXTURES_DIR, else /fixtures (the Docker mount), else ../fixtures from src/.
module FixtureHelpers
  def fixtures_dir
    candidates = [ ENV["FIXTURES_DIR"], "/fixtures", Rails.root.join("../fixtures").to_s ].compact_blank
    dir = candidates.find { |path| File.directory?(File.join(path, "external", "kit")) }
    dir or raise "No fixtures folder found. Tried: #{candidates.join(', ')}"
  end

  # The whole capture: { "_capture" => {...}, "body" => {...} }
  def kit_fixture(name)
    JSON.parse(File.read(File.join(fixtures_dir, "external", "kit", "#{name}.json")))
  end

  # Just the response body Kit sent.
  def kit_body(name)
    kit_fixture(name).fetch("body")
  end
end

RSpec.configure { |config| config.include FixtureHelpers }
