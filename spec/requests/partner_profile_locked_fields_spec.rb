# frozen_string_literal: true

require "rails_helper"

# What BonID verified at approval can't be changed by the partner's own
# forms, even with a hand-crafted request: department_sector "cep" would
# make a bank the election authority (voter status on its scans).
RSpec.describe "Partner profile: verified fields are locked", type: :request do
  let(:partner) do
    create(:partner, name: "Banque Test", email: "ops@banque.test", sector: "finance", department_sector: "commercial_bank",
                     verified_at: Time.current, guidelines_accepted_at: Time.current,
                     description: "Bank", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end
  let(:forged) do
    { name: "Renamed", email: "evil@x.test", sector: "cep", department_sector: "cep", plan: "enterprise",
      contact_person: "Marie", website: "https://banque.test" }
  end

  before { sign_in admin, scope: :partner_admin }

  it "the profile form ignores name, email and sector, and saves the rest" do
    sector = partner.sector # derived from department_sector by the model
    patch partner_portal_partner_admin_profile_path, params: { partner: forged }

    partner.reload
    expect(partner).to have_attributes(name: "Banque Test", email: "ops@banque.test", sector: sector,
                                       department_sector: "commercial_bank", contact_person: "Marie", website: "https://banque.test")
    expect(partner.election_authority?).to be(false)
  end

  it "the profile-completion endpoint can't set the sector either" do
    sector = partner.sector
    patch partner_portal_profile_complete_path, params: { partner: forged }

    expect(partner.reload).to have_attributes(department_sector: "commercial_bank", sector: sector, name: "Banque Test")
    expect(partner.election_authority?).to be(false)
  end

  it "shows name and email read-only on the profile page" do
    get edit_partner_portal_partner_admin_profile_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Banque Test", "ops@banque.test")
    expect(response.body).not_to include('name="partner[name]"', 'name="partner[email]"', 'name="partner[department_sector]"')
  end
end
