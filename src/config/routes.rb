Rails.application.routes.draw do
  # Health check for the deploy script and the smoke test: 200 when the app boots, 500 when it does not.
  get "up" => "rails/health#show", as: :rails_health_check

  # The public page. Slice 0 shows a coming-soon note; Slice 5 turns it into the safety board.
  root "board#show"
end
