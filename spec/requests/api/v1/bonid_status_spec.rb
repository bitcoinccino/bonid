# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Api::V1::BonidStatus", type: :request, real_auth: true do
  let!(:partner) { create(:partner, verified_at: Time.current, active: true, raw_api_key: "test_api_key") }

  let(:headers) { { "X-Partner-Api-Key" => "test_api_key", "Content-Type" => "application/json" } }


  describe "GET /api/v1/bonid_status" do
    context "when BonID exists and is approved" do
      let!(:user) { create(:user, :with_address, bonid: "HT2025-123") }
      let!(:submission) { create(:identity_submission, user: user, status: :approved, verified_at: Time.current) }

      it "returns active status" do
        get "/api/v1/bonid_status", params: { bonid: user.bonid }, headers: headers
        expect(response).to have_http_status(:ok)
        json = JSON.parse(response.body)
        expect(json["bonid"]).to eq(user.bonid)
        expect(json["status"]).to eq("verified")
      end

      it "returns a per-verification reference and never the reviewer's name" do
        get "/api/v1/bonid_status", params: { bonid: user.bonid }, headers: headers
        verification = JSON.parse(response.body)["verification"]
        expect(verification["reference"]).to eq(submission.uuid)
        expect(verification).not_to have_key("verified_by")
      end

      it "returns no personal data, photo or QR without consent" do
        get "/api/v1/bonid_status", params: { bonid: user.bonid }, headers: headers
        json = JSON.parse(response.body)
        expect(json).not_to have_key("citizen")
        expect(json["access_level"]).to eq("verification_only")
        expect(json["verification"].keys).to contain_exactly("verified_on", "expires_at", "reference", "update_pending", "pending_update_type")
        expect(json["verification"]["update_pending"]).to be(false)
      end
    end

    context "when BonID does not exist" do
      it "returns not_found" do
        get "/api/v1/bonid_status", params: { bonid: "INVALID-BONID" }, headers: headers
        expect(response).to have_http_status(:not_found)
      end
    end

    context "when BonID param missing" do
      it "returns bad_request" do
        get "/api/v1/bonid_status", headers: headers
        expect(response).to have_http_status(:bad_request)
      end
    end
  end
end
