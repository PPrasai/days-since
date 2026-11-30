# Loads and checks config/app_manifest.yml once, after the app and its autoloaded classes are ready, so a wrong
# manifest stops the app from starting and the message names the check or endpoint to fix (AC-042, QA-09).
# There is no environment variable that points at another file.
Rails.application.config.after_initialize do
  Canary::Manifest.boot!
end
