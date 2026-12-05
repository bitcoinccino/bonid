# frozen_string_literal: true

require "rails_helper"

# Every partner dashboard scans BonIDs on its own card (typed or camera);
# there's no separate /partner_portal/scans page to link to anymore.
RSpec.describe "Partner dashboard scan card", type: :request do
  SECTORS = {
    "commercial_bank" => "finance",
    "hospital"        => "healthcare",
    "embassy"         => "diplomacy",
    "dgi"             => "government",
    "immigration"     => "government",
    "onaca"           => "government",
    "cep"             => "government"
  }.freeze

  SECTORS.each do |dept, sector|
    it "shows the in-card camera on the #{dept} dashboard" do
      partner = create(:partner, sector: sector, department_sector: dept, verified_at: Time.current,
                                 guidelines_accepted_at: Time.current,
                                 guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
      admin = create(:user, partner: partner, guidelines_confirmed_at: Time.current)
      admin.add_role(:partner_admin)
      sign_in admin, scope: :partner_admin

      get partner_portal_dashboard_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("lookup-modal#openCamera", 'id="dashboard-qr-reader"')
      expect(response.body).not_to include("/partner_portal/scans")
    end
  end
end
