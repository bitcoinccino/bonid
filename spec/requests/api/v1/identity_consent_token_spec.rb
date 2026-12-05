# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Api::V1::Identity with consent_token", type: :request, real_auth: true do
  include ActiveSupport::Testing::TimeHelpers

  let!(:partner) { create(:partner, :approved, raw_api_key: "test_api_key") }
  let(:headers)  { { "X-Partner-Api-Key" => "test_api_key", "Content-Type" => "application/json" } }

  let!(:citizen)    { create(:user, :with_address, bonid: "BZ-1970-M-ND-P2334-0B6") }
  let!(:submission) { create(:identity_submission, :approved, user: citizen) }

  def approved_consent(type, scopes: %w[profile])
    TransactionConsent.create!(citizen: citizen, partner: partner, transaction_type: type, scopes: scopes).tap do |c|
      c.update_columns(status: TransactionConsent.statuses[:approved], decided_at: Time.current)
    end
  end

  def fetch(consent)
    get "/api/v1/identity/#{citizen.bonid}", params: { consent_token: consent.consent_token }, headers: headers
  end

  context "money movement (one-time token)" do
    let(:consent) { approved_consent("wire_transfer") }

    it "returns the data once, then refuses the token" do
      fetch(consent)
      expect(response).to have_http_status(:ok)

      fetch(consent)
      expect(response).to have_http_status(:gone)
      expect(JSON.parse(response.body)["error"]).to match(/consumed/)
    end
  end

  context "identity check (reusable within the window)" do
    let(:consent) { approved_consent("kyc_check") }

    it "can be read more than once inside 10 minutes" do
      2.times do
        fetch(consent)
        expect(response).to have_http_status(:ok)
      end
    end

    it "is refused after the 10-minute window" do
      consent
      travel_to(11.minutes.from_now) do
        fetch(consent)
        expect(response).not_to have_http_status(:ok)
      end
    end
  end

  context "address scope" do
    address_keys = %w[address department commune street_address locality
                      communal_section arrondissement postal_code country]

    it "returns every address part from the citizen's profile when address is approved" do
      fetch(approved_consent("kyc_check", scopes: %w[profile address]))
      expect(response).to have_http_status(:ok)

      identity = JSON.parse(response.body)["identity"]
      expect(identity).to include(
        "street_address"   => "123 Rue Test",
        "locality"         => "Port-au-Prince",
        "communal_section" => "1re Section Test",
        "commune"          => "Port-au-Prince",
        "arrondissement"   => "Port-au-Prince",
        "department"       => "Ouest",
        "postal_code"      => "HT6000",
        "country"          => "Haiti"
      )
      expect(identity["address"]).to include("HT6000")
    end

    it "returns no address part when address is not approved" do
      fetch(approved_consent("kyc_check", scopes: %w[profile]))
      expect(response).to have_http_status(:ok)

      identity = JSON.parse(response.body)["identity"]
      expect(identity.keys & address_keys).to be_empty
    end
  end

  context "verification and biometrics" do
    it "never sends the reviewer's name, and hides both biometrics blocks without identity:verify" do
      fetch(approved_consent("account_opening", scopes: %w[profile]))
      expect(response).to have_http_status(:ok)

      identity = JSON.parse(response.body)["identity"]
      expect(identity).to have_key("verification")
      expect(identity["verification"]).not_to have_key("verified_by")
      expect(identity["verification"]["reference"]).to eq(submission.uuid)
      expect(identity).not_to have_key("biometrics")
      expect(identity).not_to have_key("biometric_verification")
    end

    it "returns both biometrics blocks with identity:verify, still without the reviewer's name" do
      submission.update!(metadata: (submission.metadata || {}).merge(
        "liveness"   => { "passed" => true, "confidence" => 98.4 },
        "face_match" => { "status" => "match", "similarity" => 96.1 }
      ))

      fetch(approved_consent("account_opening", scopes: %w[profile identity:verify]))
      expect(response).to have_http_status(:ok)

      identity = JSON.parse(response.body)["identity"]
      expect(identity["verification"]).not_to have_key("verified_by")
      expect(identity).to have_key("biometrics")
      expect(identity["biometric_verification"]).to include("liveness_passed" => true, "face_matched" => true)
    end
  end

  context "contact scopes" do
    before { citizen.update_columns(email: "jp.louis@example.com", phone: "+50937000000") }

    it "returns email and phone when the citizen approved those scopes" do
      fetch(approved_consent("account_opening", scopes: %w[profile email phone]))
      expect(response).to have_http_status(:ok)

      identity = JSON.parse(response.body)["identity"]
      expect(identity).to include("email" => "jp.louis@example.com", "phone" => "+50937000000")
    end

    it "returns only the contact field that was approved" do
      fetch(approved_consent("account_opening", scopes: %w[profile email]))

      identity = JSON.parse(response.body)["identity"]
      expect(identity["email"]).to eq("jp.louis@example.com")
      expect(identity).not_to have_key("phone")
    end

    it "returns neither without the email or phone scopes" do
      fetch(approved_consent("account_opening", scopes: %w[profile]))

      identity = JSON.parse(response.body)["identity"]
      expect(identity).not_to have_key("email")
      expect(identity).not_to have_key("phone")
    end
  end

  context "exactly what the citizen approved" do
    it "adds nothing for the transaction type (kyc_check gets no face data unless asked)" do
      citizen.update_columns(sex: "male", nationality: "Haïtien")
      fetch(approved_consent("kyc_check", scopes: %w[profile address]))
      expect(response).to have_http_status(:ok)

      body = JSON.parse(response.body)
      expect(body["granted_scopes"]).to eq(%w[profile address])
      expect(body["identity"].keys & %w[biometrics biometric_verification]).to be_empty # photo is part of profile
    end

    it "returns canonical sex and nationality whatever was stored" do
      citizen.update_columns(sex: "female", nationality: "Haïtienne")
      fetch(approved_consent("account_opening", scopes: %w[profile]))

      identity = JSON.parse(response.body)["identity"]
      expect(identity["sex"]).to eq("F")
      expect(identity["nationality"]).to eq("Haitian")
    end
  end

  context "photo link" do
    def photo_path
      URI(JSON.parse(response.body)["identity"]["photo_url"]).path
    end

    it "works right away and stops working once it expires" do
      fetch(approved_consent("account_opening", scopes: %w[profile]))
      path = photo_path

      get path
      expect(response).to have_http_status(:redirect)

      travel 11.minutes do
        get path
        expect(response).to have_http_status(:not_found)
      end
    end

    it "never outlives the consent's data window by more than the 2-minute floor" do
      consent = approved_consent("account_opening", scopes: %w[profile])
      consent.update_columns(decided_at: 9.minutes.ago) # about 1 minute of window left
      fetch(consent)
      path = photo_path

      travel 3.minutes do
        get path
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  context "address abroad" do
    it "returns city, state and ZIP for a US address, and no Haitian fields" do
      citizen.address.update!(country: "United States", street_address: "1234 Miramar Pkwy", street_address_2: "Apt 2B",
                              city: "Miramar", state: "FL", postal_code: "33025")

      fetch(approved_consent("kyc_check", scopes: %w[profile address]))

      identity = JSON.parse(response.body)["identity"]
      expect(identity).to include(
        "address" => "1234 Miramar Pkwy, Apt 2B, Miramar, FL 33025, United States",
        "street_address" => "1234 Miramar Pkwy", "street_address_2" => "Apt 2B",
        "city" => "Miramar", "state" => "FL", "postal_code" => "33025", "country" => "United States",
        "commune" => nil, "department" => nil, "communal_section" => nil
      )
    end
  end
end
