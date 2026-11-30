# travel_to / travel for request and job specs (CON-days-since-002 I-04: replays at 300 s and 301 s).
RSpec.configure do |config|
  config.include ActiveSupport::Testing::TimeHelpers
  config.after { travel_back }
end
