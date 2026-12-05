# frozen_string_literal: true

# The one rulebook for deciding an identity submission, used by both the
# admin and the reviewer portals: approve, reject, stage in BonBin / BadBin,
# or answer a BonID reset request. Every call records who decided (a
# reviewer in submission.reviewer, an admin in submission.reviewed_by_admin)
# and returns a Result the controller turns into a flash message.
#
# - A submission with a fraud flag (face 1:N duplicate or 1:1 no-match) is
#   approved only with an override reason, saved in metadata["security_override"].
# - The citizen gets one email per decision. Staging in a bin is not a
#   decision: the rejection email goes out when the BadBin is rejected.
# - Reviewers act only on pending submissions. Admins may also decide one
#   already decided (e.g. reject an approved BonID).
class SubmissionReview
  Result = Struct.new(:ok, :message, :overrode, keyword_init: true) do
    def ok? = ok
  end

  # by: an AdminUser, or a reviewer (User)
  def initialize(submission, by:)
    @submission = submission
    @actor = by
  end

  def admin? = @actor.is_a?(AdminUser)

  def fraud_flag?
    dedup = @submission.metadata&.dig("face_dedup")
    match = @submission.face_match_result
    (dedup.present? && dedup["duplicate"] == true) || (match.present? && match["status"] == "no_match")
  end

  # override: { security_override: "true", reason: "verified_in_person", notes: "..." }
  def approve!(override: {})
    return failure("This submission is already approved.") if @submission.status_approved?
    return failure("Only pending submissions can be approved.") unless admin? || @submission.status_pending?
    return failure("Cannot approve submission without a signature.") unless @submission.signature.attached?

    flagged = fraud_flag?
    if flagged
      return failure("This submission has security flags. Use the override modal to approve.") unless override[:security_override].to_s == "true"
      return failure("Override justification is required to approve a flagged submission.") unless OverrideReasons.valid?(override[:reason])
      if override[:reason].to_s == "other" && override[:notes].blank?
        return failure("Please provide additional details when selecting 'Other' as override reason.")
      end
    end

    ActiveRecord::Base.transaction do
      record_override(override) if flagged
      @submission.update!(
        status:             :approved,
        verified_at:        Time.current,
        expires_at:         1.year.from_now,
        verification_token: SecureRandom.hex(20),
        qr_png_base64:      nil,
        staged_for:         :none,
        **decided_by
      )
      @submission.user.generate_bonid! if @submission.user.bonid.blank?
      @submission.assign_bonid_from_user if @submission.respond_to?(:assign_bonid_from_user)
      @submission.regenerate_combined_qr! if @submission.respond_to?(:regenerate_combined_qr!)
    end

    deliver { UserMailer.bonid_approved(@submission.user, @submission) }
    Result.new(ok: true, message: "Submission approved and BonID issued.", overrode: flagged)
  rescue ActiveRecord::RecordInvalid => e
    failure("Approval failed: #{e.record.errors.full_messages.to_sentence}")
  end

  def reject!(reason:, other: nil)
    return failure("Only pending submissions can be rejected.") unless admin? || @submission.status_pending?
    return failure("Please select or provide a rejection reason.") if reason.blank? && other.blank?
    return failure("Unknown rejection reason.") if reason.present? && !IdentitySubmission.rejection_reasons.key?(reason.to_s)

    @submission.update!(status: :rejected, rejection_reason: reason.presence, other_reason: other,
                        staged_for: :none, **decided_by)
    deliver { UserMailer.bonid_rejected(@submission.user, @submission) }
    Result.new(ok: true, message: "Submission rejected.")
  rescue ActiveRecord::RecordInvalid => e
    failure("Rejection failed: #{e.record.errors.full_messages.to_sentence}")
  end

  # Stages for an admin's bulk decision; nothing is sent to the citizen yet
  def stage!(bin, reason: nil, other: nil)
    return failure("This submission is already finalized.") unless @submission.status_pending?

    if bin == :badbin
      return failure("Please select a rejection reason.") if reason.blank?
      return failure("Unknown rejection reason.") unless IdentitySubmission.rejection_reasons.key?(reason.to_s)

      @submission.update!(staged_for: :badbin, rejection_reason: reason, other_reason: other, **decided_by)
      Result.new(ok: true, message: "Submission added to BadBin for future rejection.")
    else
      @submission.update!(staged_for: :bonbin, **decided_by)
      Result.new(ok: true, message: "Submission added to BonBin for future approval.")
    end
  rescue ActiveRecord::RecordInvalid => e
    failure("Could not move the submission: #{e.record.errors.full_messages.to_sentence}")
  end

  def approve_reset!
    return failure("No reset request to approve.") if @submission.reset_requested_at.blank?

    @submission.update!(
      verification_token:   SecureRandom.hex(40),
      verified_at:          Time.current,
      expires_at:           1.year.from_now,
      reset_requested_at:   nil,
      reset_request_status: :approved,
      status:               :approved,
      reissued_at:          Time.current,
      **decided_by
    )
    deliver { UserMailer.bonid_reset_approved(@submission.user, @submission) }
    Result.new(ok: true, message: "Reset approved and BonID reissued.")
  end

  def reject_reset!(reason:, other: nil)
    return failure("Please select or provide a rejection reason.") if reason.blank? && other.blank?
    return failure("No reset request to reject.") if @submission.reset_requested_at.blank?

    @submission.update!(reset_rejection_reason: reason, reset_other_reason: other,
                        reset_request_status: :rejected, **decided_by)
    deliver { UserMailer.bonid_reset_rejected(@submission.user, @submission) }
    Result.new(ok: true, message: "Reset request rejected.")
  end

  private

  def decided_by = admin? ? { reviewed_by_admin: @actor } : { reviewer: @actor }

  def record_override(override)
    dedup = @submission.metadata&.dig("face_dedup")
    match = @submission.face_match_result
    @submission.metadata = (@submission.metadata || {}).merge(
      "security_override" => {
        "approved_by"      => @actor.email,
        "approver_type"    => (admin? ? "AdminUser" : "Reviewer"),
        "approver_id"      => @actor.id,
        "override_reason"  => override[:reason],
        "override_notes"   => override[:notes],
        "overridden_at"    => Time.current.iso8601,
        "flags_overridden" => {
          "face_dedup" => dedup.present? && dedup["duplicate"] == true,
          "face_1to1"  => match.present? && match["status"] == "no_match"
        }
      }
    )
  end

  # A mail failure never undoes a decision already saved
  def deliver
    yield.deliver_later
  rescue StandardError => e
    Rails.logger.error("[SubmissionReview] mail failed for submission #{@submission.id}: #{e.message}")
  end

  def failure(message) = Result.new(ok: false, message: message)
end
