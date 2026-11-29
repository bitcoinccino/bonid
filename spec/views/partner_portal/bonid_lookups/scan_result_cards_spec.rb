# frozen_string_literal: true

require "rails_helper"

# The two cards a partner sees after a lookup: "Visual Verification
# Required" and, once confirmed, the verified result.
RSpec.describe "partner_portal/bonid_lookups scan result cards", type: :view do
  let(:partner)    { create(:partner) }
  let(:submission) { create(:identity_submission, status: :approved) }

  before { assign(:current_partner, partner) }

  %w[scan_result_pending_confirmation scan_result_valid].each do |card|
    it "renders #{card} with a round photo" do
      render partial: "partner_portal/bonid_lookups/#{card}",
             locals: { user: submission.user, submission: submission, partner: partner }

      expect(rendered).to include("profile-photo")
      expect(rendered).to match(/\.profile-photo \{[^}]*border-radius: 50%/m)
    end
  end

  # Was a 500: the "Kreye yon Sèvis" link pointed at a route that doesn't exist
  it "links a partner with no services yet to the new-service page (Services on)" do
    original = ENV["CITIZEN_SERVICES_ENABLED"]
    ENV["CITIZEN_SERVICES_ENABLED"] = "true"
    render partial: "partner_portal/bonid_lookups/scan_result_valid",
           locals: { user: submission.user, submission: submission, partner: partner }

    expect(rendered).to include(new_partner_portal_service_path)
  ensure
    original.nil? ? ENV.delete("CITIZEN_SERVICES_ENABLED") : ENV["CITIZEN_SERVICES_ENABLED"] = original
  end
end
