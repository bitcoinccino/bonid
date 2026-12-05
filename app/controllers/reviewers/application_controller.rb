# app/controllers/reviewers/application_controller.rb
module Reviewers
  class ApplicationController < ApplicationController
    layout "reviewer"
    before_action :authenticate_reviewer!
    before_action :set_fraud_alert_count
    before_action :track_last_seen

    # --------------------------------------------------------
    # AUTH CHECK — signed in on the :reviewer Devise scope, with the
    # reviewer role and a VERIFIED BonID. A session whose user has since
    # lost either is ended, not just turned away.
    # --------------------------------------------------------
    def authenticate_reviewer!
      return if current_reviewer

      sign_out(:reviewer) if warden.authenticated?(:reviewer)
      redirect_to new_reviewer_session_path,
        alert: "You must have a VERIFIED BonID to continue."
    end

    # --------------------------------------------------------
    # CURRENT REVIEWER — the :reviewer session's user, only while they
    # still hold the role and a verified BonID. (Its own ivar: Devise's
    # current_reviewer caches the raw session user in @current_reviewer.)
    # --------------------------------------------------------
    def current_reviewer
      return @verified_reviewer if defined?(@verified_reviewer)

      user = warden.authenticate(scope: :reviewer)
      @verified_reviewer = (user if user&.has_role?(:reviewer) && user.bonid_verified?)
    end
    helper_method :current_reviewer

    def set_fraud_alert_count
      @fraud_alerts_count = Rails.cache.fetch("admin/fraud_alerts_count", expires_in: 2.minutes) do
        IdentitySubmission
          .where(status: :rejected)
          .where(rejection_reason: "duplicate_identity")
          .where("created_at > ?", 30.days.ago)
          .count
      end
    end

    # --------------------------------------------------------
    # TRACK LAST SEEN — Updates every 5 minutes max (avoids DB spam)
    # --------------------------------------------------------
    def track_last_seen
      return unless current_reviewer

      if current_reviewer.last_seen_at.nil? || current_reviewer.last_seen_at < 5.minutes.ago
        current_reviewer.update_column(:last_seen_at, Time.current)
      end
    end
  end
end
