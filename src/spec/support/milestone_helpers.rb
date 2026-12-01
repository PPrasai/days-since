# Helpers for the Slice 3 specs (milestones and the two checks that read them): a connection with a baseline, the Kit
# stubs the tag flow talks to, and a stored event. Every stub body is a real fixture with the smallest override.
# Nothing here reads .env and every token is a fake string.
module MilestoneHelpers
  TAGS_URL = "https://api.kit.com/v4/tags".freeze
  MANIFEST_TAG = "milestone-reader".freeze
  TAG_ID = 26_586_596
  SUBSCRIBER_ID = 4_412_185_600

  # A connection that is not due for a refresh (30 hours left), so fresh_token makes no Kit call.
  def milestone_connection(baseline:, **attributes)
    make_connection(**{ baseline_total: baseline, expires_at: 30.hours.from_now }.merge(attributes))
  end

  def total_body(total)
    kit_body("subscribers_list.total_count").deep_merge("pagination" => { "total_count" => total })
  end

  def stub_total(total)
    stub_request(:get, KitOauthHelpers::TOTAL_URL).to_return(status: 200, body: total_body(total).to_json)
  end

  # The real tags_list body with the given names, ids counting up from TAG_ID.
  def tags_body(names, has_next_page: false)
    body = kit_body("tags_list").deep_dup
    body["tags"] = names.each_with_index.map { |name, i| { "id" => TAG_ID + i, "name" => name, "created_at" => "2026-11-29T13:58:42Z" } }
    body["pagination"]["has_next_page"] = has_next_page
    body
  end

  def stub_tags_list(*bodies)
    stub_request(:get, TAGS_URL).to_return(*bodies.map { |body| { status: 200, body: body.to_json } })
  end

  def stub_tag_create(name: MANIFEST_TAG, status: 201)
    body = kit_body("tags_create").deep_merge("tag" => { "name" => name })
    stub_request(:post, TAGS_URL).to_return(status: status, body: body.to_json)
  end

  def tag_subscriber_url(tag_id: TAG_ID, subscriber_id: SUBSCRIBER_ID)
    "#{TAGS_URL}/#{tag_id}/subscribers/#{subscriber_id}"
  end

  def stub_tag_subscriber(tag_id: TAG_ID, subscriber_id: SUBSCRIBER_ID, tagged_at: "2026-12-02T10:00:06Z")
    body = kit_body("tags_tag_subscriber").deep_merge("subscriber" => { "id" => subscriber_id, "tagged_at" => tagged_at })
    stub_request(:post, tag_subscriber_url(tag_id: tag_id, subscriber_id: subscriber_id)).to_return(status: 201, body: body.to_json)
  end

  # The stubs of the happy path: the tag exists already, and tagging answers 201.
  def stub_tagging(subscriber_id: SUBSCRIBER_ID, tagged_at: "2026-12-02T10:00:06Z")
    stub_tags_list(tags_body([ MANIFEST_TAG ]))
    stub_tag_subscriber(subscriber_id: subscriber_id, tagged_at: tagged_at)
  end

  def make_subscriber_event(subscriber_id: SUBSCRIBER_ID, kit_event_id: SecureRandom.uuid)
    WebhookEvent.create!(kit_event_id: kit_event_id, event_type: "subscriber.created", delivery_id: 1, subscriber_id: subscriber_id)
  end

  # The Kit-side call counts of one example, for "exactly one tag request".
  def tag_requests = a_request(:post, %r{\Ahttps://api\.kit\.com/v4/tags/\d+/subscribers/\d+\z})
  def kit_requests = a_request(:any, /api\.kit\.com/)
end

RSpec.configure { |config| config.include MilestoneHelpers }
