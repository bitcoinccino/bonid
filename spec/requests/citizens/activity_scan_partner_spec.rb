# frozen_string_literal: true

require "rails_helper"

# A partner lookup in Activité: the partner's name and logo, never the
# internet provider of the scanner's IP, and the region abroad.
RSpec.describe "Activité — partner lookups", type: :request do
  let(:citizen)    { create(:user, :profile_complete, :verified, preferred_locale: "fr") }
  let(:submission) { citizen.identity_submissions.status_approved.first }
  let(:partner)    { create(:partner, name: "Digicel Haïti") }

  before do
    png = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
    partner.logo.attach(io: StringIO.new(png), filename: "logo.png", content_type: "image/png")
    scan = QrScan.create!(identity_submission: submission, partner: partner, manual: true, verified_by: "Partner",
                          city: "Pembroke Pines", region: "Florida", country: "US",
                          organization: "Comcast Cable Communications", scanned_at: 1.hour.ago)
    QrScanLog.create!(qr_scan: scan, identity_submission: submission, partner: partner,
                      organization: "Comcast Cable Communications",
                      city: "Pembroke Pines", region: "Florida", country: "US", scanned_at: 1.hour.ago)
    sign_in citizen, scope: :citizen
  end

  it "shows the partner's logo and name with the city and region, not the IP provider" do
    get citizens_activity_path(tab: "scans")

    row = response.body[%r{<div class="scan-log-title">.*?</div>}m]
    expect(row).to include("activity-org-logo").and include(%(width="28"))
    expect(row).to include("Digicel Haïti")
    expect(row).to include("Pembroke Pines, FL")
    expect(response.body).not_to include("Comcast")
  end
end
