# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Consent Grants API", type: :request do
  let!(:partner) { create(:partner) }
  let!(:user)    { create(:user, bonid: "MO-1968-M-OUEST-P-6790") }

  # ✅ Disable partner authentication for all API v1 controllers
  before do
    allow_any_instance_of(Api::V1::BaseController)
      .to receive(:authenticate_partner!)
      .and_return(true)
  end

  describe "POST /api/v1/request_consent" do
    it "creates a new pending consent grant for a citizen" do
      headers = {
        "X-Partner-Api-Key" => partner.raw_api_key,
        "CONTENT_TYPE" => "application/json"
      }

      post "/api/v1/request_consent",
           params: { bonid: user.bonid, scopes: %w[identity bank] },
           headers: headers,
           as: :json

      expect(response).to have_http_status(:ok)

      body = JSON.parse(response.body)
      expect(body).to include("grant_token")

      grant = ConsentGrant.find_by(grant_token: body["grant_token"])
      expect(grant).to be_present
      expect(grant.status).to eq("pending")
      expect(grant.requested_scopes).to include("identity", "bank")
    end
  end

  describe "POST /api/v1/request_consent response" do
    it "doesn't reveal the citizen's name before they approve" do
      post "/api/v1/request_consent",
           params: { bonid: user.bonid, scopes: %w[identity] },
           headers: { "X-Partner-Api-Key" => partner.raw_api_key },
           as: :json

      body = JSON.parse(response.body)
      expect(body).to include("grant_id", "grant_token", "status" => "pending", "bonid" => user.bonid)
      expect(body).not_to have_key("citizen")
      expect(response.body).not_to include(user.first_name.to_s, user.last_name.to_s) if user.first_name.present?
    end
  end

  describe "POST /api/v1/citizen/approve_consent" do
    let!(:grant) do
      create(:consent_grant,
             citizen: user,
             partner: partner,
             grant_token: "test123",
             requested_scopes: %w[identity bank],
             status: :pending)
    end

    def decide!(decision, token: "test123")
      post "/api/v1/citizen/approve_consent", params: { grant_token: token, decision: decision }, as: :json
    end

    context "without a signed-in citizen (e.g. the partner holding grant_token)" do
      it "refuses and leaves the grant pending" do
        decide!("approve")
        expect(response).to have_http_status(:unauthorized)
        expect(grant.reload).to be_pending
      end
    end

    it "is not reachable with GET (no decision links)" do
      sign_in user, scope: :citizen
      get "/api/v1/citizen/approve_consent", params: { grant_token: "test123", decision: "approve" }
      expect(response).to have_http_status(:not_found)
      expect(grant.reload).to be_pending
    end

    context "signed in as a different citizen" do
      it "can't find someone else's grant" do
        sign_in create(:user, :verified), scope: :citizen
        decide!("approve")
        expect(response).to have_http_status(:not_found)
        expect(grant.reload).to be_pending
      end
    end

    context "signed in as the owner" do
      before { sign_in user, scope: :citizen }

      it "approves with the requested scopes and an expiry" do
        decide!("approve")
        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)["status"]).to eq("approved")
        grant.reload
        expect(grant).to be_approved
        expect(grant.granted_scopes).to eq(%w[identity bank])
        expect(grant.expires_at).to be_present
      end

      it "rejecting an approved grant cancels the partner's tokens and sends consent.revoked exactly once" do
        grant.update!(status: :approved, granted_at: Time.current, granted_scopes: %w[identity bank], expires_at: 90.days.from_now)
        token = OauthAccessToken.create!(partner: partner, citizen: user, scopes: %w[openid profile], expires_at: 1.hour.from_now)

        expect { decide!("reject") }
          .to have_enqueued_job(ConsentWebhookJob).with(grant.id, "consent.revoked").exactly(:once)

        expect(response).to have_http_status(:ok)
        expect(grant.reload).to be_revoked
        expect(token.reload.revoked_at).to be_present
      end

      it "returns not found for an unknown token" do
        decide!("approve", token: "fake_token")
        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
