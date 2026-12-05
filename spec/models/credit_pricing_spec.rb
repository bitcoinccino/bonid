# frozen_string_literal: true

require "rails_helper"

# v1 prices (2026-11-29): what partners are actually charged.
RSpec.describe CreditLedgerEntry, "v1 pricing" do
  it "charges $0.10 / $0.45 / $0.85 for the three tiers on sale" do
    expect(described_class.cost_for("PartnerPortal::BonidLookupsController#create")).to eq(BigDecimal("0.10"))
    expect(described_class.cost_for("Api::V1::IdentityController#status")).to eq(BigDecimal("0.10"))
    expect(described_class.cost_for("Api::V1::IdentityController#show")).to eq(BigDecimal("0.45"))
    expect(described_class.cost_for("Api::V1::ConsentsController#request_consent")).to eq(BigDecimal("0.45"))
    expect(described_class.cost_for("Api::V1::VerificationsController#verify_identity")).to eq(BigDecimal("0.85"))
    expect(described_class::CRYPTO_CREDIT_COST).to eq(BigDecimal("0.85"))
  end

  it "uses the same price for the dashboard lookup in both portals" do
    expect(PartnerPortal::BonidLookupsController::PORTAL_LOOKUP_COST).to eq(BigDecimal("0.10"))
    expect(Ajan::BonidLookupsController::PORTAL_LOOKUP_COST).to eq(BigDecimal("0.10"))
  end

  it "charges health, physical, civil, social and emergency-contact data at the Verification price" do
    v = BigDecimal("0.45")
    # Consents are charged on the first read of the data (sending is free)
    expect(described_class.cost_for("Api::V1::IdentityController#show", transaction_type: "medical_consultation")).to eq(v)
    expect(described_class.cost_for("Api::V1::IdentityController#show", transaction_type: "civil_registry")).to eq(v)
    expect(described_class.cost_for("Api::V1::ConsentsController#request_consent", scopes: %w[health physical])).to eq(v)
    expect(described_class.cost_for("Api::V1::IdentityController#status", scopes: %w[social])).to eq(v) # never the cheaper endpoint price
    expect(described_class.cost_for("Api::V1::VerificationsController#verify_identity", scopes: %w[civil])).to eq(BigDecimal("0.85")) # nor below it
    expect(described_class::CREDIT_TIERS.keys).to eq(%w[Standard Verification Premium])
    expect(described_class.constants).not_to include(:HEALTH_BIOMETRIC_COST, :CIVIL_SOCIAL_COST)
  end

  it "names each cost by its tier, whatever the prices" do
    expect(described_class.tier_for("PartnerPortal::BonidLookupsController#create")).to eq("Standard")
    expect(described_class.tier_for("Api::V1::IdentityController#show")).to eq("Verification")
    expect(described_class.tier_for("Api::V1::CrimeStatusController#show")).to eq("Premium")
    expect(described_class.tier_for("Api::V1::PublicController#bonid_lookup")).to eq("Free")
  end
end
