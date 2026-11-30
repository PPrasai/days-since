Rails.application.routes.draw do
  # Health check for the deploy script and the smoke test: 200 when the app boots, 500 when it does not.
  get "up" => "rails/health#show", as: :rails_health_check

  # The public safety board (Slice 5): the page, and the same facts as JSON. The page always answers HTML, even to a
  # client that asks for JSON, and the JSON route has no other format.
  root "board#show", defaults: { format: "html" }
  get "incidents.json" => "board#incidents", as: :incidents_json, format: false, defaults: { format: "json" }

  # Kit sends its events here. Signature-authenticated, so CSRF is skipped for this one action only.
  post "webhooks/kit" => "webhooks#create"

  # Connect the app to Kit with OAuth (Slice 2). /auth/kit needs the admin password; the callback is guarded by the
  # state nonce only. GET only: there is no route that changes anything on a POST.
  get "auth/kit" => "auth/kit#authorize", as: :auth_kit
  get "auth/kit/callback" => "auth/kit#callback", as: :auth_kit_callback

  # The owner's incident list and classify form (CON-days-since-003 section 3). Basic auth, CSRF on.
  get "admin" => "admin/incidents#index", as: :admin
  patch "admin/incidents/:id" => "admin/incidents#update", as: :admin_incident
end
