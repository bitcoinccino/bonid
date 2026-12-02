# frozen_string_literal: true

require "rails_helper"

# Partner admin sign-in uses the citizen sign-in layout and palette, in
# each language, and points agents to their email-code sign-in.
RSpec.describe "Partner sign-in page", type: :request do
  it "renders in the citizen auth layout with the partner form" do
    get partners_login_path(lang: "en")
    expect(response).to have_http_status(:ok)
    body = response.body
    expect(body).to include('class="citizen-auth', "auth-left", "login-card", "Partner Portal")
    expect(body).to include('name="partner_admin[email]"', 'name="partner_admin[password]"')
    expect(body).to include(new_partner_admin_password_path, new_partner_path, new_agent_session_path)
    expect(body).not_to include("#172F55")
  end

  { "fr" => "Portail partenaire", "ht" => "Pòtay Patnè" }.each do |lang, title|
    it "is translated (#{lang})" do
      get partners_login_path(lang: lang)
      expect(response.body).to include(title)
      expect(response.body).not_to include("translation missing")
    end
  end
end

RSpec.describe "Partner sign-in form", type: :request do
  let(:partner) do
    create(:partner, name: "Banque Test", sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Bank", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let!(:admin) do
    create(:user, partner: partner, password: "signinpass1", password_confirmation: "signinpass1",
                  guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end

  it "signs a partner admin in from the new form" do
    post partner_admin_session_path(lang: "en"), params: { partner_admin: { email: admin.email, password: "signinpass1" } }
    expect(response).to have_http_status(:redirect)
    expect(response.location).not_to include("sign_in")
    expect(flash[:alert]).to be_blank
  end

  it "keeps a wrong password on the sign-in page" do
    post partner_admin_session_path(lang: "en"), params: { partner_admin: { email: admin.email, password: "wrong-pass" } }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).to include("citizen-auth", "login-card", 'name="partner_admin[email]"')
    expect(response.body).to include("bonid-toast-danger", "Invalid Email or password.")
  end
end

# An account linked to a partner but without the partner_admin role used to
# stay signed in after the guard rejected it (wrong scope signed out), and
# then reached the portal.
RSpec.describe "Partner portal without the partner_admin role", type: :request do
  let(:partner) do
    create(:partner, name: "Banque Test", sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Bank", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let!(:not_admin) do
    create(:user, partner: partner, password: "signinpass1", password_confirmation: "signinpass1", guidelines_confirmed_at: Time.current)
  end

  it "is signed out by the sign-in guard and can't open the portal" do
    post partner_admin_session_path(lang: "en"), params: { partner_admin: { email: not_admin.email, password: "signinpass1" } }
    expect(response.location).to include("sign_in")
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("not authorized as a Partner Admin")
    expect(response.body).not_to include("already signed in")

    get partner_portal_dashboard_path
    expect(response.location).to include("sign_in")
  end

  it "is turned away by the portal when the session is already open" do
    sign_in not_admin, scope: :partner_admin
    get partner_portal_dashboard_path
    expect(response.location).to include("sign_in")
    get partner_portal_dashboard_path
    expect(response.location).to include("sign_in")
  end
end
