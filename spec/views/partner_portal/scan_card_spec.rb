# frozen_string_literal: true

require "rails_helper"

# The dashboard scan card is the only place a partner looks up a BonID:
# typed, or with the camera opened inside the card. No /scans page.
RSpec.describe "partner_portal/dashboard/_scan_card", type: :view do
  let(:partner) { create(:partner) }

  before { assign(:current_partner, partner) }

  it "opens the camera inside the card instead of linking to a scans page" do
    render partial: "partner_portal/dashboard/scan_card"

    expect(rendered).to include('data-action="lookup-modal#openCamera"')
    expect(rendered).to include('id="dashboard-qr-reader"')
    expect(rendered).to include('data-action="lookup-modal#closeCamera"')
    expect(rendered).not_to include("/partner_portal/scans")
  end

  it "hands the scanner its status messages in the staff member's language" do
    I18n.with_locale(:ht) { render partial: "partner_portal/dashboard/scan_card" }

    expect(rendered).to include("data-scan-messages=")
    expect(CGI.unescapeHTML(rendered)).to include("N ap verifye idantite a…")
  end

  it "keeps typed lookup on the same card" do
    render partial: "partner_portal/dashboard/scan_card"

    expect(rendered).to include('data-action="submit->lookup-modal#submitManual"')
    expect(rendered).to include(partner_portal_bonid_lookups_path)
  end

  it "no longer routes /partner_portal/scans" do
    expect(Rails.application.routes.url_helpers).not_to respond_to(:partner_portal_scans_path)
    expect { Rails.application.routes.recognize_path("/partner_portal/scans") }
      .to raise_error(ActionController::RoutingError)
  end
end
