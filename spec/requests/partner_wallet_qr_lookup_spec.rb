# frozen_string_literal: true

require "rails_helper"

# Scanning a citizen's dashboard wallet QR ("Voir QRcode") with the partner
# scanner. The QR is a link carrying a 60-second rotating token.
RSpec.describe "Partner scans a citizen's wallet QR", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:partner) do
    create(:partner, sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current,
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end
  let(:stream) { { "Accept" => "text/vnd.turbo-stream.html" } }
  let!(:citizen) do
    create(:identity_submission, :approved).tap { |s| s.update_columns(bonid: "DL-1988-M-OU-P8697XDS", verified_at: Time.current) }
  end

  before do
    redis = instance_double(Redis, get: nil, incr: 1, expire: true, del: 1)
    allow(Redis).to receive(:new).and_return(redis)
    sign_in admin, scope: :partner_admin
  end

  def scan(token)
    post partner_portal_bonid_lookups_path,
         params: { bonid_lookup: { bonid: "", wallet_token: token } }, headers: stream
  end

  it "verifies the citizen from the live token and logs a QR (not manual) scan" do
    citizen.rotate_qr_for_citizen!

    expect { scan(citizen.reload.verification_token) }.to change(QrScan, :count).by(1)
    expect(response.body).to include('data-result-type="valid"').or include("Date of Birth")
    expect(QrScan.last.manual).to be(false)
  end

  it "still verifies a token that rotated out within the grace period" do
    old = citizen.verification_token
    citizen.rotate_qr_for_citizen!

    scan(old)
    expect(response.body).to include('data-result-type="valid"').or include("Date of Birth")
  end

  it "rejects a token past its grace period" do
    old = citizen.verification_token
    citizen.rotate_qr_for_citizen!

    travel(IdentitySubmission::QR_TOKEN_GRACE + 1.second) do
      expect { scan(old) }.not_to change(QrScan, :count)
      expect(response.body).to include('data-result-type="invalid"')
      # The scanner's status line reads this to say "QR expired", not "not found"
      expect(response.body).to include('data-result-status="expired_or_not_found"')
    end
  end
end
