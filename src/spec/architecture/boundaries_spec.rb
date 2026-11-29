require "rails_helper"
require "tmpdir"
require "fileutils"

# AS section 3 (layering) and SPEC section 6: the rules that keep outside services behind their own folders.
# Each rule is a pattern plus the places allowed to use it. The scan is a plain text search, on purpose:
# it must not depend on the code it is guarding.
RSpec.describe "Architecture boundaries" do
  let(:kit_only) do
    {
      "api.kit.com" => /api\.kit\.com/,
      "Faraday" => /Faraday/,
      "X-Kit-Api-Key" => /X-Kit-Api-Key/i
    }
  end

  # Returns "path: rule" strings for every app/ file that names a Kit-only thing outside app/lib/kit/ (I-09),
  # or api.github.com outside Agent::Notify.
  def violations_under(app_dir)
    found = []
    Dir.glob(File.join(app_dir, "**", "*")).select { |path| File.file?(path) }.each do |path|
      relative = path.delete_prefix("#{app_dir}/")
      text = File.read(path, encoding: "UTF-8", invalid: :replace, undef: :replace)
      unless relative.start_with?("lib/kit/") || relative == "lib/kit.rb"
        kit_only.each { |label, pattern| found << "app/#{relative}: names #{label}" if text.match?(pattern) }
      end
      unless relative.match?(%r{(\A|/)agent/notify\.rb\z})
        found << "app/#{relative}: names api.github.com" if text.include?("api.github.com")
      end
    end
    found
  end

  it "keeps api.kit.com, Faraday and X-Kit-Api-Key inside app/lib/kit/ (CON-001 I-09)" do
    expect(violations_under(Rails.root.join("app").to_s)).to eq([])
  end

  it "notices a violation (the check itself works)" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "controllers"))
      FileUtils.mkdir_p(File.join(dir, "lib/kit"))
      File.write(File.join(dir, "controllers/bad_controller.rb"), "Faraday.get('https://api.kit.com/v4/account')\n")
      File.write(File.join(dir, "controllers/bad_header.rb"), "headers['x-kit-api-key'] = 'k'\n")
      File.write(File.join(dir, "controllers/bad_github.rb"), "url = 'https://api.github.com/repos'\n")
      File.write(File.join(dir, "lib/kit/fine.rb"), "Faraday.get('https://api.kit.com/v4/account')\n")

      expect(violations_under(dir)).to contain_exactly(
        "app/controllers/bad_controller.rb: names api.kit.com",
        "app/controllers/bad_controller.rb: names Faraday",
        "app/controllers/bad_header.rb: names X-Kit-Api-Key",
        "app/controllers/bad_github.rb: names api.github.com"
      )
    end
  end

  it "has no LLM provider or key anywhere under src/ (SPEC section 6)" do
    skipped_dirs = %w[log tmp storage vendor node_modules]
    self_path = "spec/architecture/boundaries_spec.rb"
    pattern = /anthropic|openai|ANTHROPIC_API_KEY/i
    top = Dir.children(Rails.root).reject { |name| skipped_dirs.include?(name) }
    files = top.flat_map { |name| Dir.glob(Rails.root.join(name, "**", "*").to_s, File::FNM_DOTMATCH).push(Rails.root.join(name).to_s) }

    hits = files.select { |path| File.file?(path) }
      .map { |path| path.delete_prefix("#{Rails.root}/") }
      .reject { |relative| relative == self_path || relative.start_with?("public/assets/") }
      .select { |relative| File.read(Rails.root.join(relative), encoding: "BINARY").match?(pattern) }

    expect(hits).to eq([])
  end
end
