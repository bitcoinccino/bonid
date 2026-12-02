# frozen_string_literal: true

require "rails_helper"

# Agent Portal sign-in: citizen_auth look in en/fr/ht, no email in the URL,
# and the same reply whether or not the email belongs to an agent.
RSpec.describe "Agent Portal sign-in", type: :request do
  let(:partner) do
    create(:partner, name: "Zelltest", sector: "fintech", department_sector: "fintech", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Fintech", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let!(:agent) { create(:user, :verified, partner: partner).tap { |u| u.add_role(:partner_agent) } }

  { "fr" => "Portail Agent", "en" => "Agent Portal", "ht" => "Pòtay Ajan" }.each do |lang, title|
    it "shows the email step in the sign-in look (#{lang})" do
      get ajan_otp_sign_in_path(lang: lang)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("citizen-auth", "login-card", "auth-left", title, 'name="agent[email]"', partners_login_path)
      expect(response.body).not_to include("translation missing", "linear-gradient(135deg, #00209F")
    end
  end

  it "gives an unknown email the same reply and sends no code" do
    expect {
      post ajan_otp_sign_in_path(lang: "en"), params: { agent: { email: "nobody@example.com" } }
    }.not_to have_enqueued_mail
    expect(response).to redirect_to(ajan_verify_otp_path(lang: "en"))
    follow_redirect!
    expect(response.body).to include("If this email belongs to an agent account", "no•••@example.com")
    expect(response.body).not_to include("Okenn kont")

    post ajan_verify_otp_path(lang: "en"), params: { otp: "123456" }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).to include("The code is invalid or has expired.")
  end

  it "signs an agent in with the emailed code, without the email in any URL" do
    code = nil
    allow_any_instance_of(CitizenOtpService).to receive(:generate!).and_wrap_original { |m, *a, **k| code = m.call(*a, **k) }

    post ajan_otp_sign_in_path(lang: "fr"), params: { agent: { email: agent.email } }
    expect(response.location).not_to include(CGI.escape(agent.email))
    expect(response.location).not_to include("email=")
    follow_redirect!
    expect(CGI.unescapeHTML(response.body)).to include("Saisissez votre code", "#{agent.email[0, 2]}•••@")

    agent.update_column(:preferred_locale, "fr")
    post ajan_verify_otp_path(lang: "en"), params: { otp: code }
    # Opens in the agent's saved language
    expect(response).to redirect_to(ajan_tablo_path(lang: "fr"))
  end
end
