# frozen_string_literal: true

require "rails_helper"

# Partner-facing side of the face-check rule: the decide endpoint refuses a
# code approval with 403 face_check_required, and partners see how the
# citizen approved (verification_method).
RSpec.describe "Transaction consent face check (API)", type: :request, real_auth: true do
  OTP_CODE = "135791"

  let!(:partner) { create(:partner, :approved, raw_api_key: "test_api_key") }
  let(:api)      { { "X-Partner-Api-Key" => "test_api_key", "Content-Type" => "application/json" } }
  let(:json)     { { "Content-Type" => "application/json" } }
  let!(:citizen) { create(:user, :with_address, :identity_verified, bonid: "DL-1990-M-OU-P0000-TST") }

  before { allow(TransactionConsentService).to receive(:generate_otp).and_return(OTP_CODE) }

  def request_consent(scopes)
    post "/api/v1/transaction_consents",
         params: { bonid: citizen.bonid, transaction_type: "kyc_check", scopes: scopes }.to_json, headers: api
    expect(response).to have_http_status(:created), response.body
    JSON.parse(response.body)["consent_token"]
  end

  def decide(token, decision)
    post "/api/v1/transaction_consents/#{token}/decide", params: { otp: OTP_CODE, decision: decision }.to_json, headers: json
  end

  def summary(token)
    get "/api/v1/transaction_consents/#{token}", headers: api
    JSON.parse(response.body)
  end

  it "refuses a code approval when identity:verify was requested, without using an attempt" do
    token = request_consent(%w[profile identity:verify])

    decide(token, "approve")
    expect(response).to have_http_status(:forbidden)
    expect(JSON.parse(response.body)["reason"]).to eq("face_check_required")
    expect(TransactionConsent.find_by(consent_token: token).otp_attempts).to eq(0)
    expect(summary(token)).to include("status" => "pending", "verification_method" => nil)
  end

  it "still accepts a decline with the code" do
    token = request_consent(%w[profile identity:verify])

    decide(token, "deny")
    expect(response).to have_http_status(:ok)
    expect(summary(token)).to include("status" => "denied", "verification_method" => nil)
  end

  it "reports otp when a routine request is approved with the code" do
    token = request_consent(%w[profile address])

    decide(token, "approve")
    expect(response).to have_http_status(:ok)
    expect(JSON.parse(response.body)["verification_method"]).to eq("otp")
    expect(summary(token)["verification_method"]).to eq("otp")
  end

  it "reports biometric when approved with the face check" do
    token = request_consent(%w[profile identity:verify])
    TransactionConsent.find_by(consent_token: token)
                      .update_columns(status: TransactionConsent.statuses[:approved], decided_at: Time.current, biometric_verified_at: Time.current)

    expect(summary(token)["verification_method"]).to eq("biometric")
  end
end
