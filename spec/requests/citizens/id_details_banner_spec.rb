# frozen_string_literal: true

require "rails_helper"

# Dashboard banner for incomplete ID details: says exactly what's missing,
# for the citizen's document type, and disappears once a verification is
# submitted (the details are locked then).
RSpec.describe "ID details banner", type: :request do
  def banner_for(attrs, submission: nil)
    citizen = create(:user, :profile_complete, preferred_locale: "fr")
    citizen.update_columns(attrs)
    create(:identity_submission, submission, user: citizen) if submission
    sign_in citizen, scope: :citizen
    get citizens_dashboard_path
    response.body[%r{<div id="legacy-cin-alert".*?</ul>}m]
  end

  let(:fr) { ->(k) { I18n.t("citizen_portal.dashboard.legacy_cin.#{k}", locale: :fr) } }

  it "asks a CIN holder for the NINU and the card number when the NINU sits in the card field" do
    banner = banner_for({ id_type: "cin", id_number: "0123456789", ninu: nil })
    expect(banner).to include(fr.("needs_ninu_html"), fr.("needs_card_html"))
  end

  it "doesn't ask a passport holder for a NINU (optional for a passport)" do
    expect(banner_for({ id_type: "passport", id_number: "R10772334", ninu: nil })).to be_nil
  end

  it "asks a passport holder to fix the passport number, with passport wording" do
    banner = banner_for({ id_type: "passport", id_number: "0123456789", ninu: nil })
    expect(banner).to include(fr.("needs_passport_html"))
    expect(banner).not_to include(fr.("needs_ninu_html"), fr.("needs_card_html"))
  end

  it "is hidden while a verification is pending" do
    expect(banner_for({ id_type: "cin", id_number: "0123456789", ninu: nil }, submission: :pending)).to be_nil
  end
end
