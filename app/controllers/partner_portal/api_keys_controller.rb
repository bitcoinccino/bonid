# frozen_string_literal: true

module PartnerPortal
  class ApiKeysController < PartnerPortal::BaseController
    before_action :authenticate_partner_admin!

    # Developer console: getting-started checklist, credentials (dates, never
    # the stored hash), quick start, API health from the COMPLETE request log
    # (partner_api_logs), and a collapsed test console. Citizen consents live
    # on Verifications → Consents.
    def index
      @partner = @current_partner
      @oauth_app = OauthApplication.find_by(partner_id: @current_partner.id)
      @new_api_key_token = flash[:new_api_key_token]
      @oauth_secret_url = flash[:oauth_secret_url]
      @health = ApiHealth.new(@current_partner)
      @checklist = build_checklist
      @test_grants = @current_partner.consent_grants.where(status: :approved)
                                     .where("expires_at > ?", Time.current)
                                     .includes(citizen: :identity_submissions)
                                     .order(created_at: :desc).limit(50)
    end

    # Regenerate the partner's API key
    def create
      new_key = @current_partner.rotate_api_key!
      PartnerAuditLog.log!(@current_partner, current_portal_user, "api_key_regenerated", {
        staff_id: current_portal_user&.id, staff_name: current_portal_user&.full_name,
        ip_address: request.remote_ip, rotated_at: Time.current.iso8601
      })
      flash[:new_api_key_token] = new_key
      redirect_to partner_portal_api_keys_path, notice: "API Key regenerated successfully."
    end

    # Rotate OAuth client_secret — generates new secret, returns via one-time link
    def rotate_oauth_secret
      oauth_app = OauthApplication.find_by(partner_id: @current_partner.id)
      unless oauth_app
        redirect_to partner_portal_api_keys_path, alert: "No OAuth application found. Contact BonID support."
        return
      end

      new_secret = SecureRandom.hex(32)
      oauth_app.update_column(:secret_digest, BCrypt::Password.create(new_secret))

      # Create one-time secret link
      secret = OneTimeSecret.create_for(
        partner: @current_partner,
        payload: { client_id: oauth_app.uid, client_secret: new_secret },
        label: "Rotated OAuth Credentials",
        expires_in: 24.hours
      )

      PartnerAuditLog.create!(
        partner: @current_partner,
        event: "oauth_secret_rotated",
        details: "OAuth client_secret rotated by partner admin",
        metadata: { client_id: oauth_app.uid, rotated_at: Time.current.iso8601 }
      )

      flash[:oauth_secret_url] = secret.url
      redirect_to partner_portal_api_keys_path, notice: "OAuth secret rotated. Use the secure link below to view your new credentials."
    end

    # Generate or refresh a Bearer token for a specific consent grant
    def generate_token
      # Only a consent that is approved and not expired (the page only offers
      # those; this stops a forged request for a revoked or expired one)
      grant = @current_partner.consent_grants.where(status: :approved)
                              .where("expires_at > ?", Time.current)
                              .find(params[:grant_id])

      # Find existing active token for this partner + citizen
      token = OauthAccessToken.where(
        partner: @current_partner,
        citizen_id: grant.citizen_id
      ).active.first

      if token.present?
        # Active token exists — reuse it
        flash[:bearer_token] = token.token
        flash[:bearer_grant_id] = grant.id
      else
        # Create a new token with scopes from the consent grant
        scope_list = Array(grant.granted_scopes.presence || grant.requested_scopes).map(&:to_s)
        token = OauthAccessToken.create!(
          partner: @current_partner,
          citizen_id: grant.citizen_id,
          scopes: scope_list,
          expires_at: 1.hour.from_now
        )
        flash[:bearer_token] = token.token
        flash[:bearer_grant_id] = grant.id
      end

      # Nobody can mint a bearer token for a citizen without a trail
      PartnerAuditLog.log!(@current_partner, current_portal_user, "oauth_test_token_generated", {
        staff_id: current_portal_user&.id, staff_name: current_portal_user&.full_name,
        citizen_id: grant.citizen_id, consent_grant_id: grant.id,
        token_id: token.id, expires_at: token.expires_at&.iso8601,
        ip_address: request.remote_ip, generated_at: Time.current.iso8601
      })

      redirect_to partner_portal_api_keys_path, notice: "Bearer token generated. Copy it — it expires in 1 hour."
    rescue ActiveRecord::RecordNotFound
      redirect_to partner_portal_api_keys_path, alert: "Consent grant not found."
    end

    private

    # 4 steps a new integration goes through; each is true once done
    def build_checklist
      [
        { key: :api_key, done: @partner.api_key_digest.present? },
        { key: :oauth,   done: @oauth_app.present? },
        { key: :first_call, done: @health.ever_succeeded? },
        { key: :no_errors,  done: @health.ever_succeeded? && @health.errors_24h.zero? }
      ]
    end
  end
end
