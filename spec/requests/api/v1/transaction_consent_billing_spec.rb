# frozen_string_literal: true

require "rails_helper"

# Transaction consents are charged once: free to send, charged on the first
# successful read of the approved data (Premium if it needed the face check,
# Verification otherwise), later reads free.
RSpec.describe "Transaction consent billing", type: :request, real_auth: true do
  let!(:partner) do
    create(:partner, :approved, :with_credits, raw_api_key: "test_api_key").tap do |p|
      p.update_column(:allowed_transaction_types, TransactionConsent::VALID_TRANSACTION_TYPES)
    end
  end
  let(:api) { { "X-Partner-Api-Key" => "test_api_key", "Content-Type" => "application/json" } }
  let!(:citizen) { create(:user, :with_address, :identity_verified, bonid: "DL-1990-M-OU-P0000-TST") }

  # Billing is switched off in the test environment; switch it on here.
  before do
    [ Api::V1::IdentityController, Api::V1::TransactionConsentsController ].each do |klass|
      allow_any_instance_of(klass).to receive(:skip_plan_enforcement?).and_return(false)
    end
  end

  def ledger = CreditLedgerEntry.where(partner_id: partner.id).order(:id)
  def balance = partner.reload.credit_balance

  def approved_consent(type, scopes:)
    TransactionConsent.create!(citizen: citizen, partner: partner, transaction_type: type, scopes: scopes).tap do |c|
      c.update_columns(status: TransactionConsent.statuses[:approved], decided_at: Time.current)
    end
  end

  def read(consent)
    get "/api/v1/identity/#{citizen.bonid}", params: { consent_token: consent.consent_token }, headers: api
  end

  it "charges nothing to send a request, even for crypto" do
    start = balance
    %w[kyc_check crypto_buy].each do |type|
      body = { bonid: citizen.bonid, transaction_type: type, scopes: %w[profile] }
      body[:amount] = 100 if TransactionConsent::MONEY_MOVEMENT_TYPES.include?(type)
      post "/api/v1/transaction_consents", params: body.to_json, headers: api
      expect(response).to have_http_status(:created), response.body
    end
    expect(ledger).to be_empty
    expect(balance).to eq(start)
  end

  it "charges a face-check consent once, at the Premium price" do
    consent = approved_consent("kyc_check", scopes: %w[profile identity:verify])
    start = balance

    read(consent)
    expect(response).to have_http_status(:ok)
    expect(response.headers["X-BonID-Credits-Used"]).to eq("0.85")

    read(consent)
    expect(response).to have_http_status(:ok)
    expect(response.headers["X-BonID-Credits-Used"]).to be_nil

    expect(ledger.pluck(:amount)).to eq([ BigDecimal("-0.85") ])
    expect(ledger.last.description).to start_with("Premium")
    expect(balance).to eq(start - BigDecimal("0.85"))
  end

  it "charges a routine consent once, at the Verification price" do
    consent = approved_consent("kyc_check", scopes: %w[profile address])

    2.times { read(consent); expect(response).to have_http_status(:ok) }

    expect(ledger.pluck(:amount)).to eq([ BigDecimal("-0.45") ])
    expect(ledger.last.description).to start_with("Verification")
  end

  it "charges a one-time wire transfer consent once, and nothing for the refused second read" do
    consent = approved_consent("wire_transfer", scopes: %w[profile])

    read(consent)
    expect(response).to have_http_status(:ok)
    read(consent)
    expect(response).to have_http_status(:gone)

    expect(ledger.pluck(:amount)).to eq([ BigDecimal("-0.85") ])
  end

  it "charges nothing when the citizen declined" do
    consent = approved_consent("kyc_check", scopes: %w[profile])
    consent.update_columns(status: TransactionConsent.statuses[:denied])

    read(consent)
    expect(response).not_to have_http_status(:ok)
    expect(ledger).to be_empty
  end

  it "keeps Sign in with BonID and status checks of a consent free" do
    expect(CreditLedgerEntry.cost_for("Api::V1::UserinfoController#show")).to eq(0)
    expect(CreditLedgerEntry.cost_for("Api::V1::TransactionConsentsController#show")).to eq(0)
    expect(CreditLedgerEntry.cost_for("Api::V1::TransactionConsentsController#create", transaction_type: "crypto_buy")).to eq(0)
  end
end
