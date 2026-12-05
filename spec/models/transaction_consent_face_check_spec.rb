# frozen_string_literal: true

require "rails_helper"

# Face-check-only approvals, how the citizen approved, the citizen-facing
# reasons, and the once-per-consent billing claim.
RSpec.describe TransactionConsent, "face check, verification method, reasons, billing claim", type: :model do
  let(:partner) { create(:partner, :approved) }
  let(:citizen) { create(:user, :identity_verified) }

  def consent(type, scopes: %w[profile], **attrs)
    described_class.create!(citizen: citizen, partner: partner, transaction_type: type, scopes: scopes, **attrs)
  end

  describe "#face_check_required? and #face_check_reason" do
    it "requires it when the partner asks for identity:verify, whatever the type" do
      c = consent("kyc_check", scopes: %w[profile identity:verify])
      expect(c.face_check_required?).to be(true)
      expect(c.face_check_reason).to eq(:identity_verify)
    end

    it "requires it for wire transfers" do
      c = consent("wire_transfer")
      expect(c.face_check_required?).to be(true)
      expect(c.face_check_reason).to eq(:wire_transfer)
    end

    it "requires it for every crypto type" do
      described_class::CRYPTO_TYPES.each do |type|
        c = consent(type)
        expect(c.face_check_required?).to be(true), type
        expect(c.face_check_reason).to eq(:crypto), type
      end
    end

    it "lets a code approve routine requests" do
      %w[kyc_check p2p_transfer medical_consultation].each do |type|
        c = consent(type, scopes: %w[profile address])
        expect(c.face_check_required?).to be(false), type
        expect(c.face_check_reason).to be_nil, type
      end
    end

    it "explains every reason in all three languages" do
      %i[identity_verify wire_transfer crypto].each do |reason|
        %i[en fr ht].each do |locale|
          expect(I18n.t("transaction_consents.face_check_reason.#{reason}", locale: locale, partner: "Zèllus", raise: true)).to be_present
        end
      end
    end
  end

  describe "#verification_method" do
    let(:c) { consent("kyc_check") }

    it "is nil until approved" do
      expect(c.verification_method).to be_nil
      c.update_columns(status: described_class.statuses[:denied], decided_at: Time.current)
      expect(c.reload.verification_method).to be_nil
    end

    it "is otp when approved with the code" do
      c.update_columns(status: described_class.statuses[:approved], decided_at: Time.current)
      expect(c.reload.verification_method).to eq("otp")
    end

    it "is biometric when approved with the face check" do
      c.update_columns(status: described_class.statuses[:approved], decided_at: Time.current, biometric_verified_at: Time.current)
      expect(c.reload.verification_method).to eq("biometric")
    end

    it "is part of the summary partners get" do
      c.update_columns(status: described_class.statuses[:approved], decided_at: Time.current)
      expect(c.reload.summary).to include(verification_method: "otp")
    end
  end

  describe "#purpose_key" do
    {
      "kyc_check" => "account", "lending_kyc" => "account",
      "wire_transfer" => "money", "remittance" => "money",
      "crypto_buy" => "crypto",
      "medical_consultation" => "medical",
      "visa_processing" => "consular",
      "civil_registry" => "civil_registry", "voter_status" => "voter_status",
      "age_verification" => "default"
    }.each do |type, key|
      it "gives #{type} the #{key} reason" do
        expect(described_class.new(transaction_type: type).purpose_key).to eq(key)
      end
    end

    it "has a translated reason for every type in all three languages" do
      described_class::VALID_TRANSACTION_TYPES.each do |type|
        key = described_class.new(transaction_type: type).purpose_key
        %i[en fr ht].each do |locale|
          expect(I18n.t("transaction_consents.purpose.#{key}", locale: locale, raise: true)).to be_present, "#{type} (#{locale})"
        end
      end
    end
  end

  describe "#claim_billing!" do
    let(:c) do
      consent("kyc_check", metadata: { "face_comparison" => { "similarity" => 99.1 } })
    end

    it "lets exactly one request claim the charge" do
      expect(c.billed?).to be(false)
      expect(c.claim_billing!).to be(true)
      expect(c.billed?).to be(true)

      again = described_class.find(c.id)
      expect(again.billed?).to be(true)
      expect(again.claim_billing!).to be(false)
    end

    it "keeps the rest of the metadata" do
      c.claim_billing!
      expect(c.reload.metadata["face_comparison"]).to eq({ "similarity" => 99.1 })
      expect(c.metadata["billed_at"]).to be_present
    end
  end
end
