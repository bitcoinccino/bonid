# frozen_string_literal: true

module Citizens
  class ConsentsController < BaseController
    before_action :authenticate_citizen!
    before_action :set_citizen
    before_action :set_consent, only: %i[approve destroy show]

    # ======================================================
    # 🔍 Index
    # ======================================================
    def index
      @consent_grants = @citizen.consent_grants
                                .includes(partner: { logo_attachment: :blob })
                                .order(created_at: :desc)
                                .page(params[:page]).per(20)

      respond_to do |format|
        format.html
        format.json { render json: @consent_grants.as_json(include: { partner: { only: %i[id name sector slug] } }) }
      end
    end

    # ======================================================
    # 🟢 Allow a pending partner request (from the card or the email link)
    # Only the signed-in owner can reach it (set_consent scopes the lookup to
    # this citizen; anyone else's id just says "not found"),
    # and only the scopes the partner actually requested are granted.
    # ======================================================
    def approve
      consent = @consent
      return redirect_to(citizens_consents_path, alert: t("alerts.consents.grant_failed")) unless consent.pending?

      consent.generate_grant_token if consent.grant_token.blank?
      consent.grant!(scopes: consent.requested_scopes)
      System::OauthNotifier.consent_approved(consent).deliver_later rescue nil
      ConsentWebhookJob.perform_later(consent.id, "consent.approved") rescue nil

      redirect_to citizens_consents_path,
                  notice: t("alerts.consents.granted", partner: consent.partner&.name || "Partner")
    end

# ======================================================
# ❌ Revoke access
# ======================================================
    def destroy
      @consent = @citizen.consent_grants.find(params[:id])

      # revoke! cancels the partner's tokens, logs it and queues the
      # consent.revoked webhook — don't repeat any of that here (it used to
      # send the webhook twice).
      @consent.revoke!(reason: "Citizen revoked from dashboard")

      # Notify partner by email (non-critical)
      System::OauthNotifier.consent_revoked(@consent).deliver_later rescue nil

      @consent_grants = @citizen.consent_grants.includes(partner: { logo_attachment: :blob }).order(created_at: :desc)
      flash.now[:notice] = t("alerts.consents.revoked", partner: @consent.partner.name)

      respond_to do |format|
        format.turbo_stream
        format.html { redirect_to citizens_consents_path, notice: t("alerts.consents.removed") }
      end
    rescue => e
      Rails.logger.error("Consent revocation failed: #{e.message}\n#{e.backtrace.join("\n")}")
      flash.now[:alert] = t("alerts.consents.revoke_failed")
      @consent_grants = @citizen.consent_grants.includes(partner: { logo_attachment: :blob }).order(created_at: :desc)
      respond_to do |format|
        format.turbo_stream
        format.html { redirect_to citizens_consents_path, alert: t("alerts.consents.revoke_failed") }
      end
    end

    # ======================================================
    # 🧾 Detailed view of a single consent
    # ======================================================
    def show; end

    private

    # ------------------------------------------------------
    # Helpers
    # ------------------------------------------------------
    def set_citizen
      @citizen = current_citizen
    end

    def set_consent
      @consent = @citizen.consent_grants.find(params[:id])
    rescue ActiveRecord::RecordNotFound
      redirect_to citizens_consents_path, alert: t("alerts.consents.not_found")
    end
  end
end
