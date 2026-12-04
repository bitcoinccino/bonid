# frozen_string_literal: true

require "rails_helper"

# The API page (developer console) and the Consents tab on Verifications.
RSpec.describe "Partner developer console", type: :request do
  let(:partner) do
    create(:partner, sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current,
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end

  before { sign_in admin, scope: :partner_admin }

  def log!(status:, at: 1.hour.ago, ms: 50, path: "/api/v1/identity/DL-1988-M-OU-P8697XDS")
    PartnerApiLog.create!(partner: partner, endpoint: path, request_method: "GET", status_code: status,
                          status: (status < 300 ? 0 : 1), requested_at: at, response_time_ms: ms)
  end

  describe "Sign in with BonID button" do
    it "shows both variants and a copyable snippet, escaped, with placeholders before OAuth is set up" do
      get partner_portal_api_keys_path(lang: "en")

      expect(response.body).to include("Sign in with BonID button", "bonid-btn--blue", "bonid-btn--light")
      expect(response.body).to include("&lt;a class=&quot;bonid-btn bonid-btn--blue&quot;") # shown as code, not rendered
      expect(response.body).to include("client_id=YOUR_CLIENT_ID")
      expect(response.body).to include("Konekte / Kontinye ak BonID", "48px tall", "220px wide", "12px above and below")
    end

    it "fills in the partner's own client ID and redirect URI" do
      app = create(:oauth_application, partner: partner, redirect_uri: "https://zellus.example/auth/bonid/callback")

      get partner_portal_api_keys_path(lang: "en")

      expect(response.body).to include("client_id=#{app.uid}")
      expect(response.body).to include("redirect_uri=#{ERB::Util.url_encode('https://zellus.example/auth/bonid/callback')}")
      expect(response.body).not_to include("client_id=YOUR_CLIENT_ID")
    end
  end

  describe "credentials" do
    it "never shows the stored key fingerprint, only its dates" do
      partner.rotate_api_key!

      get partner_portal_api_keys_path(lang: "en")

      expect(response.body).not_to include(partner.reload.api_key_digest.first(10))
      expect(response.body).to include("Created or last rotated", "Last API call", "Regenerate")
    end

    it "shows the same identity endpoint as the examples" do
      get partner_portal_api_keys_path(lang: "en")

      expect(response.body).to include("GET #{"http://www.example.com"}/api/v1/identity/:bonid")
      expect(response.body).not_to include("/api/v1/verify_identity")
    end

    it "writes regenerating the key to the audit log" do
      expect { post partner_portal_api_keys_path }
        .to change { PartnerAuditLog.where(event: "api_key_regenerated").count }.by(1)
    end
  end

  describe "health (complete log, not the 1-in-25 sample)" do
    it "counts every request and shows the last errors with BonIDs masked" do
      8.times { log!(status: 200) }
      log!(status: 404, at: 30.minutes.ago)
      log!(status: 200, at: 3.days.ago)

      get partner_portal_api_keys_path(lang: "en")

      health = ApiHealth.new(partner)
      expect([ health.calls_24h, health.calls_7d, health.errors_24h ]).to eq([ 9, 10, 1 ])
      expect(health.error_rate_7d).to eq(10.0)
      expect(response.body).to include("Errors, last 7 days", "404", "DL-****-*-**-697XDS")
      expect(response.body).not_to include("DL-1988-M-OU-P8697XDS")
    end
  end

  describe "getting started" do
    it "tracks the 4 steps" do
      partner.rotate_api_key!
      log!(status: 200)

      get partner_portal_api_keys_path(lang: "en")

      expect(response.body).to include("3 / 4 done") # key, first call, no errors; OAuth missing
    end
  end

  describe "test console" do
    let!(:grant) { create(:consent_grant, :approved, partner: partner) }

    it "is collapsed and records every token in the audit log" do
      get partner_portal_api_keys_path(lang: "en")
      expect(response.body).to include('<details class="api-card test-console">')

      expect { post generate_token_partner_portal_api_keys_path(grant_id: grant.id) }
        .to change { PartnerAuditLog.where(event: "oauth_test_token_generated").count }.by(1)
      expect(PartnerAuditLog.last.metadata).to include("staff_id" => admin.id, "citizen_id" => grant.citizen_id)
    end

    it "refuses revoked or expired consents" do
      revoked = create(:consent_grant, :revoked, partner: partner)

      expect { post generate_token_partner_portal_api_keys_path(grant_id: revoked.id) }.not_to change(OauthAccessToken, :count)
      expect(flash[:alert]).to eq("Consent grant not found.")
    end
  end

  describe "Consents tab on Verifications" do
    it "lists the partner's consents with masked BonIDs" do
      create(:consent_grant, :approved, partner: partner)
      create(:consent_grant, partner: create(:partner)) # someone else's

      get partner_portal_verifications_path(tab: "consents", lang: "en")

      expect(response.body).to include("Consents", "Active", "1 consent · 1 active")
      expect(response.body).not_to include("Generate test token")
    end

    it "is no longer on the API page" do
      create(:consent_grant, :approved, partner: partner)

      get partner_portal_api_keys_path(lang: "en")

      expect(response.body).not_to include("Citizens Who Granted Access")
    end
  end
end
