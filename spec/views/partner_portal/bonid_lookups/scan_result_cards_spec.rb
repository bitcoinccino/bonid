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

# The cards follow the portal language (shared by partner and agent portals).
RSpec.describe "Scan result cards in each language", type: :view do
  {
    "invalid" => { locals: { status: :not_found, error: "BonID not found", bonid: "697XDS" },
                   "fr" => [ "BonID introuvable", "Suggestions :", "Réessayer" ],
                   "ht" => [ "Pa jwenn BonID la", "Sijesyon:", "Eseye ankò" ],
                   "en" => [ "BonID not found.", "Suggestions:", "Try again" ] },
    "multiple_matches" => { locals: { bonid: "697XDS", birth_year: nil,
                                      message: "More than one BonID ends with these characters. Enter the birth year from the card, or scan the QR code." },
                            "fr" => [ "Plusieurs BonID correspondent", "Année de naissance sur la carte" ],
                            "ht" => [ "Plis pase yon BonID koresponn", "Ane nesans sou kat la" ],
                            "en" => [ "More than one BonID matches", "Birth year on the card" ] }
  }.each do |card, spec|
    %w[fr ht en].each do |lang|
      it "renders the #{card} card in #{lang}" do
        I18n.with_locale(lang) do
          render partial: "partner_portal/bonid_lookups/scan_result_#{card}", locals: spec[:locals]
        end
        expect(CGI.unescapeHTML(rendered)).to include(*spec[lang])
        expect(rendered).not_to include("translation missing")
      end
    end
  end
end
