# frozen_string_literal: true

require "rails_helper"

RSpec.describe TransactionConsentService, ".verify_and_decide! face-check rule" do
  let(:partner) { create(:partner, :approved) }
  let(:citizen) { create(:user, :identity_verified) }
  let(:code)    { "246810" }

  def pending_consent(type, scopes: %w[profile])
    TransactionConsent.create!(citizen: citizen, partner: partner, transaction_type: type, scopes: scopes).tap do |c|
      c.update_columns(otp_digest: BCrypt::Password.create(code), otp_expires_at: 5.minutes.from_now, otp_attempts: 0)
    end
  end

  def decide(consent, decision)
    described_class.verify_and_decide!(consent: consent, otp_code: code, decision: decision, ip: "127.0.0.1")
  end

  before { allow(BonidNotifier).to receive(:notify_transaction_consent) }

  [
    [ "identity:verify requested", "kyc_check", %w[profile identity:verify] ],
    [ "a wire transfer", "wire_transfer", %w[profile] ],
    [ "a crypto transaction", "crypto_buy", %w[profile] ]
  ].each do |label, type, scopes|
    context "for #{label}" do
      let(:c) { pending_consent(type, scopes: scopes) }

      it "refuses approval with a correct code, uses no attempt and tells no one" do
        expect { decide(c, "approve") }.to raise_error(described_class::FaceCheckRequiredError)
        c.reload
        expect(c).to be_pending
        expect(c.otp_attempts).to eq(0)
        expect(BonidNotifier).not_to have_received(:notify_transaction_consent)
      end

      it "still lets the citizen decline with the code" do
        decide(c, "deny")
        expect(c.reload).to be_denied
        expect(c.verification_method).to be_nil
      end
    end
  end

  it "approves a routine request with the code and records it as otp" do
    c = pending_consent("kyc_check", scopes: %w[profile address])
    decide(c, "approve")
    expect(c.reload).to be_approved
    expect(c.verification_method).to eq("otp")
    expect(BonidNotifier).to have_received(:notify_transaction_consent).with(c)
  end
end
