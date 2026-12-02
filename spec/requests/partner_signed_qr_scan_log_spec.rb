# frozen_string_literal: true

require "rails_helper"

# A signed (Ed25519 v2) BonID QR scanned in the partner portal is recorded
# once: one QrScan (as a QR scan, not manual), one QrScanLog, one email to
# the citizen. The lookup service used to log it too, so it was doubled.
RSpec.describe "Partner scans a signed BonID QR", type: :request do
  let(:key) { Ed25519::SigningKey.generate }
  let(:partner) do
    create(:partner, sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current,
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end
  let!(:submission) do
    create(:identity_submission, :approved).tap { |s| s.update_columns(bonid: "DL-1988-M-OU-P8697XDS", verified_at: Time.current) }
  end

  before do
    allow(BonidQrSigner).to receive(:signing_key).and_return(key)
    allow(BonidQrSigner).to receive(:verify_key).and_return(key.verify_key)
    redis = instance_double(Redis, get: nil, incr: 1, expire: true, del: 1)
    allow(Redis).to receive(:new).and_return(redis)
    sign_in admin, scope: :partner_admin
  end

  it "records one QR scan, one log and one citizen email" do
    signed = BonidQrSigner.sign(bonid: submission.bonid, expires_at: 1.year.from_now).to_json

    expect {
      post partner_portal_bonid_lookups_path,
           params: { bonid_lookup: { bonid: submission.bonid, qr_payload: signed } },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(QrScan, :count).by(1)
     .and change(QrScanLog, :count).by(1)
     .and have_enqueued_mail(Citizens::QrScanMailer, :scan_alert).once

    expect(response.body).to include('data-result-type="valid"')
    expect(QrScan.last.manual).to be(false)
  end
end
