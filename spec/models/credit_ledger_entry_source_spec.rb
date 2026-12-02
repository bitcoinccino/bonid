# frozen_string_literal: true

require "rails_helper"

# History shows where each charge came from (API vs portal), from the
# endpoint the ledger already records.
RSpec.describe CreditLedgerEntry, "#source_key" do
  def entry(key) = described_class.new(endpoint_key: key)

  it "labels portal lookups and each priced API endpoint" do
    expect(entry(described_class::PORTAL_LOOKUP_ENDPOINT).source_key).to eq("portal_lookup")
    expect(entry("Api::V1::IdentityController#show").source_key).to eq("api_identity_show")
    expect(entry("Api::V1::VerificationsController#verify_identity").source_key).to eq("api_verify_identity")
  end

  it "falls back to plain API for an unmapped API endpoint, and nothing for top-ups" do
    expect(entry("Api::V1::SomethingNewController#x").source_key).to eq("api_other")
    expect(entry(nil).source_key).to be_nil
  end

  it "has a label in every language for every source" do
    keys = described_class::SOURCE_KEYS.values.uniq + [ "api_other" ]
    %i[en fr ht].each do |locale|
      keys.each do |k|
        expect(I18n.t("partner_portal.credits.source_#{k}", locale: locale, default: nil)).to be_present, "#{locale}: source_#{k} missing"
      end
    end
  end

  it "covers every priced API endpoint" do
    priced = described_class::CREDIT_COSTS.select { |_, cost| cost.positive? }.keys
    expect(priced - described_class::SOURCE_KEYS.keys).to be_empty
  end
end
