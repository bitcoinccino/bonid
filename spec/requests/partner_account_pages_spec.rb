# frozen_string_literal: true

require "rails_helper"

# Account menu: My profile (the person), Organization (the partner),
# Settings (billing + webhooks).
RSpec.describe "Partner account pages", type: :request do
  let(:partner) do
    create(:partner, name: "Banque Test", sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Bank", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, first_name: "Ana", password: "oldpassword1", password_confirmation: "oldpassword1",
                  guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end

  before { sign_in admin, scope: :partner_admin }

  it "links My profile, Organization and Settings from the account menu" do
    get partner_portal_account_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("My profile", partner_portal_account_path, edit_partner_portal_partner_admin_profile_path, partner_portal_settings_path)
  end

  describe "My profile" do
    it "saves the person's own name and phone, never the login email" do
      patch partner_portal_account_path, params: { user: { first_name: "Anaïs", last_name: "Pierre", phone: "+50933334444", email: "x@y.test" } }

      expect(response).to redirect_to(partner_portal_account_path)
      expect(admin.reload).to have_attributes(first_name: "Anaïs", last_name: "Pierre", phone: "+50933334444")
      expect(admin.email).not_to eq("x@y.test")
    end

    it "changes the password only with the current one, and keeps the admin signed in" do
      patch password_partner_portal_account_path,
            params: { user: { current_password: "wrong", password: "newpassword1", password_confirmation: "newpassword1" } }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(admin.reload.valid_password?("oldpassword1")).to be(true)

      patch password_partner_portal_account_path,
            params: { user: { current_password: "oldpassword1", password: "newpassword1", password_confirmation: "newpassword1" } }
      expect(response).to redirect_to(partner_portal_account_path(anchor: "password"))
      expect(admin.reload.valid_password?("newpassword1")).to be(true)

      get partner_portal_account_path
      expect(response).to have_http_status(:ok)
    end
  end

  describe "Organization" do
    it "has no name or email fields and saves contact details back to the page" do
      get edit_partner_portal_partner_admin_profile_path
      expect(response.body).to include("Contact", "Registered address")
      expect(response.body).not_to include("Verified details", 'name="partner[name]"', 'name="partner[email]"')

      patch partner_portal_partner_admin_profile_path, params: { partner: { contact_person: "Marie", website: "https://banque.test" } }
      expect(response).to redirect_to(edit_partner_portal_partner_admin_profile_path)
      expect(partner.reload).to have_attributes(contact_person: "Marie", website: "https://banque.test")
      expect(partner.address).to be_nil # address picker left empty: nothing created
    end

    # The partner keeps its registered address current (no BonID support step)
    it "lets the partner add the registered address and change it later" do
      section = create(:communal_section, name: "6e Section La Fosse", postal_code: "HT6180")
      commune = section.commune
      address = { department_id: commune.try(:department_id) || commune.arrondissement&.department_id,
                  arrondissement_id: commune.try(:arrondissement_id), commune_id: commune.id,
                  communal_section_id: section.id, postal_code: "HT6180" }

      get edit_partner_portal_partner_admin_profile_path
      expect(response.body).to include('id="address"', "Registered address", 'data-controller="address"')
      expect(response.body).not_to include("BonID support")

      patch partner_portal_partner_admin_profile_path, params: { partner: { address_attributes: address.merge(street_address: "12 Rue Capois") } }
      expect(response).to redirect_to(edit_partner_portal_partner_admin_profile_path)
      expect(partner.reload.address).to have_attributes(street_address: "12 Rue Capois", communal_section_id: section.id, country: "Haiti")

      patch partner_portal_partner_admin_profile_path, params: { partner: { address_attributes: address.merge(street_address: "40 Rue Pavée") } }
      expect(partner.reload.address.street_address).to eq("40 Rue Pavée")
      expect(Address.where(addressable: partner).count).to eq(1) # updated in place, not duplicated
    end
  end
end

RSpec.describe "Partner navbar language switch", type: :request do
  let(:partner) do
    create(:partner, name: "Banque Test", sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Bank", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, first_name: "Ana", guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end
  before { sign_in admin, scope: :partner_admin }

  it "offers all three languages and keeps the choice" do
    get partner_portal_dashboard_path(lang: "fr")
    body = CGI.unescapeHTML(response.body)
    expect(body).to include("pp-lang-toggle", "Kreyòl Ayisyen", "Français", "English", "Mon profil", "Se déconnecter")
    expect(body).not_to include("Bienvenue,") # no greeting, like the Agent navbar
    expect(body).to include("lang=ht", "lang=en")

    get partner_portal_team_index_path
    expect(response.body).to include("Équipe")
  end
end

RSpec.describe "Partner language preference", type: :request do
  let(:partner) do
    create(:partner, name: "Banque Test", sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Bank", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, first_name: "Ana", password: "langpass123", password_confirmation: "langpass123",
                  preferred_locale: "ht", guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end

  it "saves the language picked in the navbar, and a plain ?lang= link doesn't" do
    sign_in admin, scope: :partner_admin
    get partner_portal_team_index_path(lang: "en")
    expect(admin.reload.preferred_locale).to eq("ht")

    get partner_portal_team_index_path(lang: "fr", remember_lang: 1)
    expect(response.location).not_to include("remember_lang")
    expect(admin.reload.preferred_locale).to eq("fr")
  end

  it "opens the portal in the saved language at sign-in" do
    admin.update_column(:preferred_locale, "fr")
    post partner_admin_session_path(lang: "en"), params: { partner_admin: { email: admin.email, password: "langpass123" } }
    expect(response.location).not_to include("sign_in")
    get partner_portal_team_index_path # no ?lang=: the session carries the saved language
    expect(response.body).to include("Équipe")
  end

  it "saves the language from My profile" do
    sign_in admin, scope: :partner_admin
    patch partner_portal_account_path, params: { user: { first_name: "Ana", preferred_locale: "en" } }
    expect(admin.reload.preferred_locale).to eq("en")
    patch partner_portal_account_path, params: { user: { first_name: "Ana", preferred_locale: "xx" } }
    expect(admin.reload.preferred_locale).to eq("en")
  end
end

RSpec.describe "Partner dashboard tiles in each language", type: :request do
  let(:partner) do
    create(:partner, name: "Banque Test", sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Bank", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, first_name: "Ana", guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end
  before { sign_in admin, scope: :partner_admin }

  { "fr" => [ "Scans aujourd'hui", "Scans ce mois-ci", "Crédits", "Vérifier un citoyen" ],
    "en" => [ "Scans today", "Scans this month", "Credits", "Verify a citizen" ],
    "ht" => [ "Eskanaj Jodi a", "Eskanaj Mwa sa a", "Kredi", "Verifye Sitwayen" ] }.each do |lang, texts|
    it "shows the dashboard tiles and scan card in #{lang}" do
      get partner_portal_dashboard_path(lang: lang)
      body = CGI.unescapeHTML(response.body)
      expect(body).to include(*texts)
      expect(body).not_to include("translation missing")
    end
  end
end

