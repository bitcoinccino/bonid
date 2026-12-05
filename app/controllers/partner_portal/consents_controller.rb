# frozen_string_literal: true

module PartnerPortal
  # A Partner Admin ends a citizen's consent from Verifications → Consents
  # (the citizen asked support to disconnect, or the customer was offboarded).
  # Same path as a citizen revoke: tokens invalidated at once, the citizen is
  # emailed, consent.revoked webhook, security log, with the staff as actor.
  class ConsentsController < PartnerPortal::BaseController
    REASONS = %w[citizen_request offboarded other].freeze

    def revoke
      unless current_portal_user&.has_role?(:partner_admin)
        return redirect_to(back_path, alert: t("partner_portal.verifications.revoke_not_allowed"))
      end

      grant = @current_partner.consent_grants.find(params[:id])
      unless ConsentRegister.state(grant) == "active"
        return redirect_to(back_path, alert: t("partner_portal.verifications.revoke_not_active"))
      end

      reason = params[:reason].presence_in(REASONS) || "other"
      grant.revoke!(reason: "partner:#{reason}", by: :partner, actor: current_portal_user)
      redirect_to back_path, notice: t("partner_portal.verifications.revoked_notice", name: grant.citizen&.full_name)
    end

    private

    def back_path
      partner_portal_verifications_path(tab: "consents", status: params[:status].presence, q: params[:q].presence,
                                        lang: params[:lang].presence)
    end
  end
end
