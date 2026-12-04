# frozen_string_literal: true

require "rails_helper"

RSpec.describe ConsentScopeLabelsHelper, "icons on request cards", type: :helper do
  it "has a reason icon for every transaction type" do
    TransactionConsent::VALID_TRANSACTION_TYPES.each do |type|
      key = TransactionConsent.new(transaction_type: type).purpose_key
      expect(described_class::PURPOSE_ICONS).to have_key(key), "#{type} (#{key}) has no icon"
    end
  end

  it "has an icon for every detail a partner can request" do
    TransactionConsent::CONSENT_SCOPES.each do |scope|
      expect(described_class::SCOPE_ICONS).to have_key(scope), "#{scope} has no icon"
    end
  end

  it "uses Remix Icon line icons only" do
    (described_class::SCOPE_ICONS.values + described_class::PURPOSE_ICONS.values).each do |icon|
      expect(icon).to match(/\Ari-[a-z0-9-]+-line\z/)
    end
  end

  it "falls back for unknown codes" do
    expect(helper.consent_scope_icon("something:new")).to eq("ri-database-2-line")
    expect(helper.consent_purpose_icon("nope")).to eq(described_class::PURPOSE_ICONS["default"])
  end
end
