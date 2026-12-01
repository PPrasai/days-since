module Milestones
  # CON-days-since-003 section 2.4, the real thing. For a subscriber.created event it reads Kit's subscriber total and
  # records a Milestone for every manifest threshold m with baseline < m <= total, once each (I-10, QA-04). Only the
  # insert that wins the unique index queues TagMilestoneJob, so two events at the same moment tag once.
  #
  # The order matters. The thresholds still pending are worked out before any Kit call, so once every milestone is
  # recorded an event costs nothing. A burst (one read that passes several thresholds) gives one row per threshold, all
  # carrying this event's subscriber. Kit errors are raised as they are and nothing is written, so ProcessDeliveryJob
  # can retry the event. event is the WebhookEvent row (ids only). client is for specs; the default is the stored token.
  module Detector
    # The delayed correctness run is queued a little after the 10 minutes in which a milestone may stay untagged.
    CHECK_DELAY = 11.minutes

    def self.call(event, client: nil)
      connection = KitConnection.current or raise Kit::NotConnected, "no Kit connection has been stored yet"
      pending = pending_thresholds(connection)
      return if pending.empty?
      return skip_without_subscriber(event) if event.subscriber_id.nil?

      client ||= Kit::Client.new(access_token: Kit::TokenManager.fresh_token)
      total = client.subscriber_total
      record(connection, pending.select { |threshold| threshold <= total }, event.subscriber_id)
    end

    # Thresholds above the baseline (a baseline of 100 never earns 100, I-10) that have no row yet.
    def self.pending_thresholds(connection)
      done = Milestone.where(kit_connection_id: connection.id).pluck(:threshold)
      Canary::Manifest.milestones.select { |threshold| threshold > connection.baseline_total && !done.include?(threshold) }.sort
    end
    private_class_method :pending_thresholds

    # One INSERT per call, no wrapping transaction: the statement is the guard. Rows that lost the race to another event
    # come back missing from the result, and get no job. The jobs are queued after the insert has committed.
    def self.record(connection, thresholds, subscriber_id)
      return if thresholds.empty?

      # Rails 7 and later set created_at and updated_at in insert_all by default. The times are given here anyway, so the row
      # carries the one Time.current of this call (the correctness check reads created_at).
      now = Time.current
      rows = thresholds.map do |threshold|
        { kit_connection_id: connection.id, threshold: threshold, kit_subscriber_id: subscriber_id, created_at: now, updated_at: now }
      end
      ids = Milestone.insert_all(rows, unique_by: %i[kit_connection_id threshold], returning: %w[id]).rows.flatten
      ids.each { |id| TagMilestoneJob.perform_later(id) }
      return if ids.empty?

      Canary::Manifest.event_triggered_ids.each { |check_id| RunCheckJob.set(wait: CHECK_DELAY).perform_later(check_id) }
    end
    private_class_method :record

    # Without a subscriber id there is nobody to tag. The gap shows in milestone_correctness (rule 2). Ids only in the log.
    def self.skip_without_subscriber(event)
      Rails.logger.info("milestone: event #{event.kit_event_id} has no subscriber id, nothing recorded")
    end
    private_class_method :skip_without_subscriber
  end
end
