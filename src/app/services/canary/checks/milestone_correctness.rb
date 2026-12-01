module Canary
  module Checks
    # CON-days-since-003 section 1.1 (row milestone_correctness). It runs daily and, after each recorded milestone,
    # 11 minutes later. Two rules:
    #
    #   rule 1 (no Kit call)  a Milestone of this connection with no tagged_at and created more than 10 minutes ago is a fail
    #   rule 2 (one Kit call) a manifest threshold m with baseline < m <= Kit's subscriber total and no Milestone row is a fail
    #
    # A fail beats an error: if rule 1 failed and the Kit call then fails, the result is still the fail. A Kit problem
    # with rule 1 clean means the check could not judge, so it is an error (a 401 too: token_health owns that signal).
    # The evidence holds thresholds, whole numbers and ages only: no subscriber id, no email, no Kit wording.
    class MilestoneCorrectness < Base
      OVERDUE_AFTER = 10.minutes

      def perform
        state = Canary::KitAccess.connection_state
        return error_with("Kit::NotConnected", "reason" => "not_connected") unless state

        overdue = overdue_rows(state[:id])
        evidence = { "baseline_total" => state[:baseline_total], "overdue" => overdue, "missing" => [] }
        total = read_total
        return kit_trouble(total, overdue, evidence) if total.is_a?(Kit::Error)

        evidence.merge!("total_count" => total, "missing" => missing_thresholds(state, total))
        overdue.empty? && evidence["missing"].empty? ? pass(evidence) : fail_with(evidence)
      end

      private

      # The total, or the Kit error that stopped us reading it (returned, so the caller can let rule 1 win).
      def read_total
        kit_client.subscriber_total
      rescue Kit::Error => e
        e
      end

      # Rule 1 already failed: keep the fail and note that rule 2 could not be read. Otherwise nothing can be judged.
      def kit_trouble(error, overdue, evidence)
        return error_with(error.class.name, kit_failure(error)) if overdue.empty?

        fail_with(evidence.merge("rule_2_error" => kit_failure(error)["reason"]))
      end

      def overdue_rows(connection_id)
        now = clock.call
        Milestone.untagged.where(kit_connection_id: connection_id).where(created_at: ...(now - OVERDUE_AFTER)).order(:threshold).map do |row|
          { "threshold" => row.threshold, "age_minutes" => ((now - row.created_at) / 60).floor }
        end
      end

      def missing_thresholds(state, total)
        recorded = Milestone.where(kit_connection_id: state[:id]).pluck(:threshold)
        Canary::Manifest.milestones.select { |m| state[:baseline_total] < m && m <= total && !recorded.include?(m) }.sort
      end
    end
  end
end
