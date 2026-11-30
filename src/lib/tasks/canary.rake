# Canary tasks (CON-days-since-003 sections 1.2 and 5).
#
#   bin/rails canary:run_all              run every check once now, print one line per check (id, status, duration, incident)
#   bin/rails "canary:run[contract_drift]" run one check
#   bin/rails canary:write_recurring      write config/recurring.yml from config/app_manifest.yml
#
# Solid Queue 1.7.2 reads recurring tasks only from config/recurring.yml, so that file is generated from the
# manifest and a spec fails when the two disagree.
namespace :canary do
  desc "Run every check in the manifest once, now"
  task run_all: :environment do
    # Exit 0 whatever the statuses: a failing check is a result, not a task failure.
    Canary::Manifest.checks.each { |check| print_canary_run(RunCheckJob.perform_now(check.id)) }
  end

  desc "Run one check now: bin/rails canary:run[contract_drift]"
  task :run, [ :id ] => :environment do |_task, args|
    id = args[:id].to_s
    abort("canary:run: unknown check #{id.inspect}. Known: #{Canary::Manifest.checks.map(&:id).join(', ')}") unless Canary::Manifest.checks.map(&:id).include?(id)
    print_canary_run(RunCheckJob.perform_now(id))
  end

  desc "Write config/recurring.yml from config/app_manifest.yml"
  task write_recurring: :environment do
    path = Rails.root.join("config/recurring.yml")
    File.binwrite(path, Canary::Manifest.recurring_yaml)
    puts "wrote #{path.relative_path_from(Rails.root)} (#{Canary::Manifest.scheduled_checks.size} scheduled checks)"
  end

  # One line: id, status, duration, and the open incident of that check if there is one. Never evidence values.
  def print_canary_run(check_run)
    incident = Incident.open_now.find_by(check_id: check_run.check_id)
    puts [ check_run.check_id.ljust(24), check_run.status.ljust(5), "#{check_run.duration_ms}ms", (incident && "incident #{incident.id}") ].compact.join(" ").rstrip
  end
end
