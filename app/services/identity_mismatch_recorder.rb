# frozen_string_literal: true

# "Not a Match" on a typed BonID lookup (partner portal and agent portal).
#
# Every mismatch is logged internally (FailedBonidLookup with partner and
# staff, plus the partner's own audit log entry, written by the caller), and
# nobody is notified: one mismatch is almost always a typo or a lookalike
# code, and the pending card no longer shows personal data.
#
# When the same BonID collects THRESHOLD mismatches within WINDOW (from any
# partners), that looks like someone probing it: the citizen gets a security
# email and admins are asked to review it. Sent once, on the attempt that
# reaches the threshold, so a 4th or 5th mismatch doesn't email again.
class IdentityMismatchRecorder
  THRESHOLD = 3
  WINDOW = 24.hours

  def self.record!(submission:, partner:, staff:, request:)
    new(submission: submission, partner: partner, staff: staff, request: request).record!
  end

  def initialize(submission:, partner:, staff:, request:)
    @submission = submission
    @partner = partner
    @staff = staff
    @request = request
  end

  # Returns the number of mismatches on this BonID within the window.
  def record!
    FailedBonidLookup.create!(
      bonid: @submission.bonid,
      officer_id: nil,
      partner: @partner,
      reported_by: (@staff if @staff.is_a?(User)),
      reason: FailedBonidLookup::IDENTITY_MISMATCH,
      ip_address: @request&.remote_ip,
      user_agent: @request&.user_agent
    )

    count = FailedBonidLookup.identity_mismatches
                             .where(bonid: @submission.bonid)
                             .where(created_at: WINDOW.ago..)
                             .count
    alert!(count) if count == THRESHOLD
    count
  end

  private

  def alert!(count)
    partner_ids = FailedBonidLookup.identity_mismatches
                                   .where(bonid: @submission.bonid, created_at: WINDOW.ago..)
                                   .distinct.pluck(:partner_id).compact

    PartnerAuditLog.log!(@partner, @staff, "repeated_identity_mismatch", {
      bonid: @submission.bonid,
      citizen_id: @submission.user_id,
      submission_id: @submission.id,
      mismatches: count,
      window_hours: (WINDOW / 1.hour).to_i,
      partner_ids: partner_ids,
      flagged_at: Time.current.iso8601,
      action_taken: "citizen_alerted_admin_review"
    })

    if @submission.user&.email.present?
      Citizens::SecurityMailer.repeated_mismatch_alert(user: @submission.user, attempts: count).deliver_later
    end
    Admin::AdminMailer.repeated_mismatch_alert(submission: @submission, attempts: count, partner_ids: partner_ids).deliver_later
  rescue => e
    # Never break the partner's "Not a Match" because an alert failed
    Rails.logger.error("[IdentityMismatchRecorder] alert failed for #{@submission&.bonid}: #{e.class}: #{e.message}")
  end
end
