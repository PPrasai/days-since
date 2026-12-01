# Tags the subscriber who reached a milestone (SPEC section 5.3, AS section 3). Milestones::Detector inserts the row and
# queues this job with the row's id; this job makes the Kit calls and stores tagged_at. To run it again by hand for a
# stuck row: bin/rails runner "TagMilestoneJob.perform_later(MILESTONE_ID)" with the real id. A row that is already
# tagged, or gone, is skipped without a Kit call, so a second run is harmless. Rate limits and outages are retried
# (KitRetry); anything else raises at once and shows in the failed table.
# KitRetry also swaps Kit's error text for a fixed message before it reaches the log.
class TagMilestoneJob < ApplicationJob
  include KitRetry

  # A burst queues up to three of these jobs and Solid Queue runs three worker threads. Run side by side, each could list
  # no tag and create it, and Kit's answer for a duplicate name is not captured. So they run one at a time. The key is the
  # same for every row, because the tag is one per account. A blocked job waits until the running one has finished, and then
  # finds the tag already made.
  limits_concurrency to: 1, key: ->(_milestone_id) { "kit_milestone_tag" }

  # The Detector queues this job right after its insert has committed. Never defer the enqueue to a later commit.
  self.enqueue_after_transaction_commit = false

  def perform(milestone_id)
    milestone = Milestone.find_by(id: milestone_id)
    return if milestone.nil? || milestone.tagged_at

    client = Kit::Client.new(access_token: Kit::TokenManager.fresh_token)
    tagged = Milestones::Tagger.call(client: client, subscriber_id: milestone.kit_subscriber_id)
    milestone.update!(tagged_at: tagged.tagged_at)
  end
end
