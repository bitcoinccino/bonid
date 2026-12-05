# frozen_string_literal: true

require "rails_helper"

# The lookup service logs signed-QR scans for officers only; partner and
# agent controllers record their own scan, so the service must not add one.
RSpec.describe BonidLookupService, "signed QR scan logging" do
  let(:key) { Ed25519::SigningKey.generate }
  let!(:submission) do
    create(:identity_submission, :approved).tap { |s| s.update_columns(bonid: "DL-1988-M-OU-P8697XDS", verified_at: Time.current) }
  end
  let(:request) { ActionDispatch::TestRequest.create }
  let(:payload) { BonidQrSigner.sign(bonid: submission.bonid, expires_at: 1.year.from_now).merge(bonid: submission.bonid) }

  before do
    allow(BonidQrSigner).to receive(:signing_key).and_return(key)
    allow(BonidQrSigner).to receive(:verify_key).and_return(key.verify_key)
  end

  it "logs the scan once for an officer" do
    officer = create(:officer)
    expect { described_class.new(payload, officer, request: request).perform }.to change(QrScan, :count).by(1)
  end

  it "does not log for a partner or agent (their controller does)" do
    result = nil
    expect { result = described_class.new(payload, nil, request: request).perform }.not_to change(QrScan, :count)
    expect(result).to be_success
  end
end
