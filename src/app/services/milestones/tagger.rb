module Milestones
  # Finds or creates the milestone tag in Kit and puts one subscriber in it. It is shared by TagMilestoneJob and the live
  # probe (rake kit:milestone_probe), so both do exactly the same thing. It returns what Kit said, and raises the typed
  # Kit errors untouched: the callers decide what to retry.
  #
  # What Kit does when a tag name already exists is not captured ([A]). So a 2xx from the create is accepted whatever it
  # holds, and a 422 is answered by listing the tags again: a parallel job may have just made it.
  module Tagger
    # The first page of tags (Kit sends up to 500) says there is more and the tag is not on it. Creating the tag now could
    # make a duplicate, so nothing is created. Not retried: waiting does not change it.
    class TagListIncomplete < StandardError; end

    Tagged = Data.define(:tag_id, :tagged_at)

    def self.call(client:, subscriber_id:)
      tag_id = tag_id_for(client)
      body = client.tag_subscriber(tag_id: tag_id, subscriber_id: subscriber_id)
      Tagged.new(tag_id: tag_id, tagged_at: parse_time(body.dig("subscriber", "tagged_at")))
    end

    def self.tag_id_for(client)
      listing = client.tags
      found = find_tag(listing)
      return found["id"] if found
      raise TagListIncomplete, "the tag list has another page and the milestone tag is not on the first" if listing.dig("pagination", "has_next_page")

      create_tag(client)
    end
    private_class_method :tag_id_for

    # A 422 from the create means "not accepted". If a second list now has the tag, a parallel job made it: use it.
    # If not, the 422 is real and is raised again.
    def self.create_tag(client)
      client.create_tag(name: Canary::Manifest.milestone_tag).dig("tag", "id")
    rescue Kit::Unprocessable
      found = find_tag(client.tags)
      raise unless found

      found["id"]
    end
    private_class_method :create_tag

    # Kit's own case rules for tag names are not captured, so the match ignores case and outer spaces, and the lowest id
    # wins when several match. That avoids making a near-duplicate.
    def self.find_tag(listing)
      wanted = Canary::Manifest.milestone_tag
      listing["tags"].select { |tag| tag["name"].strip.casecmp?(wanted) }.min_by { |tag| tag["id"] }
    end
    private_class_method :find_tag

    # Kit's time as UTC. A value that is not an ISO 8601 time becomes now, with one log line naming only this module, so a
    # tagging that worked is never repeated just because of a time format.
    def self.parse_time(value)
      Time.iso8601(value).utc
    rescue ArgumentError, TypeError
      Rails.logger.warn("#{name}: the tagged_at from Kit was not an ISO 8601 time, using the current time")
      Time.current.utc
    end
    private_class_method :parse_time
  end
end
