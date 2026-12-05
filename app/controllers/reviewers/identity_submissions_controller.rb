# frozen_string_literal: true

module Reviewers
  class IdentitySubmissionsController < Reviewers::ApplicationController
    before_action :set_submission, only: %i[
      show update approve reject
      approve_bin reject_bin approve_reset reject_reset
    ]
    rescue_from Pundit::NotAuthorizedError, with: :not_a_reviewer_action

    # ---------------------------------------------------------------------------
    # INDEX
    # ---------------------------------------------------------------------------
    def index
      @submissions = IdentitySubmission.includes(:user)

      # Status filter (pending, approved, rejected, revoked)
      @submissions = @submissions.where(status: params[:status]) if params[:status].present?

      # Fraud alert filter (duplicate_identity rejections)
      if params[:rejection_reason].present?
        @submissions = @submissions.where(status: :rejected, rejection_reason: params[:rejection_reason])
      end

      @submissions = @submissions.order(created_at: :desc)
                                 .page(params[:page]).per(20)

      render "reviewers/identity_submissions/index"
    end

    # ---------------------------------------------------------------------------
    # SHOW — logs "view_submission" for review timer
    # ---------------------------------------------------------------------------
    def show
      ReviewerActivity.log!(
        user:       current_reviewer,
        action:     "view_submission",
        target:     @submission,
        ip_address: request.remote_ip
      )
      @qr_scan_logs = @submission.qr_scan_logs.includes(:partner, :officer) # as Admin#show
      render "reviewers/identity_submissions/show"
    end

    # ---------------------------------------------------------------------------
    # DECISIONS — taken here, as the signed-in reviewer (SubmissionReview),
    # checked by IdentitySubmissionPolicy, logged in ReviewerActivity, and
    # always back to the reviewer's page. Admin-only actions (regenerate QR,
    # verify signature, bulk decisions) have no reviewer route.
    # ---------------------------------------------------------------------------

    # The page's Approve / Reject buttons and the override modal post here
    # with approve=true or reject=true
    def update
      if params[:approve] == "true" then approve
      elsif params[:reject] == "true" then reject
      else back(alert: "Unknown update action.")
      end
    end

    def approve
      authorize @submission, :approve?
      duration = review_duration
      result = review.approve!(override: { security_override: params[:security_override],
                                           reason: params[:override_reason], notes: params[:override_notes] })
      if result.ok?
        log_decision("approve", duration: duration, status_before: "pending")
        log_override if result.overrode
      end
      back(result)
    end

    def reject
      authorize @submission, :reject?
      duration = review_duration
      result = review.reject!(reason: rejection_params[:rejection_reason], other: rejection_params[:other_reason])
      if result.ok?
        log_decision("reject", duration: duration, status_before: "pending",
                     rejection_reason: @submission.rejection_reason, other_reason: @submission.other_reason)
      end
      back(result)
    end

    def approve_bin
      authorize @submission, :approve_bin?
      back(review.stage!(:bonbin))
    end

    def reject_bin
      authorize @submission, :reject_bin?
      back(review.stage!(:badbin, reason: rejection_params[:rejection_reason], other: rejection_params[:other_reason]))
    end

    def approve_reset
      authorize @submission, :approve_reset?
      result = review.approve_reset!
      log_decision("approve", kind: "reset") if result.ok?
      back(result)
    end

    def reject_reset
      authorize @submission, :reject_reset?
      result = review.reject_reset!(reason: reset_rejection_params[:reset_rejection_reason],
                                    other: reset_rejection_params[:reset_other_reason])
      log_decision("reject", kind: "reset", rejection_reason: @submission.reset_rejection_reason) if result.ok?
      back(result)
    end

    private

    # Pundit checks the reviewer, not an admin
    def pundit_user = current_reviewer

    def review = (@review ||= SubmissionReview.new(@submission, by: current_reviewer))

    # Time since this reviewer opened the submission
    def review_duration = ReviewerActivity.review_duration_for(current_reviewer.id, @submission)

    def back(result = nil, alert: nil)
      flash_key, message = result ? [ (result.ok? ? :notice : :alert), result.message ] : [ :alert, alert ]
      redirect_to reviewers_identity_submission_path(@submission), flash_key => message
    end

    def log_decision(action, **metadata)
      ReviewerActivity.log!(
        user:       current_reviewer,
        action:     action,
        target:     @submission,
        ip_address: request.remote_ip,
        metadata:   metadata.merge(status_after: @submission.status).compact
      )
    end

    # Approved despite a fraud flag: logged on its own so admins can review it
    def log_override
      ReviewerActivity.log!(
        user:       current_reviewer,
        action:     "override_warning",
        target:     @submission,
        ip_address: request.remote_ip,
        metadata:   {
          warning_type:    @submission.metadata&.dig("face_dedup", "duplicate") == true ? "duplicate_identity" : "face_mismatch",
          override_reason: params[:override_reason],
          matched_user_id: @submission.metadata&.dig("face_dedup", "matched_user_id"),
          similarity:      @submission.metadata&.dig("face_dedup", "similarity")
        }.compact
      )
    end

    def rejection_params
      params.fetch(:identity_submission, {}).permit(:rejection_reason, :other_reason)
    end

    def reset_rejection_params
      params.fetch(:identity_submission, {}).permit(:reset_rejection_reason, :reset_other_reason)
    end

    def not_a_reviewer_action
      redirect_to reviewers_identity_submission_path(@submission), alert: "You are not allowed to do that."
    end

    def set_submission
      @submission = IdentitySubmission.find(params[:id])
    end
  end
end
