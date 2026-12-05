# frozen_string_literal: true

require "rails_helper"

# Team → Suspend sets active: false. The member's email goes out in their
# language, and the suspension actually locks them out of the portal.
RSpec.describe "Team suspension", type: :request do
  let(:partner) do
    create(:partner, name: "Zelltest", sector: "fintech", department_sector: "fintech", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Fintech", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end

  describe "emails" do
    let(:member) { create(:user, :verified, partner: partner, preferred_locale: "fr") }

    it "sends suspended, reactivated and revoked from Verifyem, in the member's language" do
      suspended   = TeamMailer.suspended(user: member, partner: partner, reason: "Contrôle interne")
      reactivated = TeamMailer.reactivated(user: member, partner: partner)
      revoked     = TeamMailer.revoked(user: member, partner: partner, role: "partner_agent")

      expect(suspended.subject).to eq("BonID : compte suspendu — Zelltest")
      expect(reactivated.subject).to eq("BonID : compte réactivé — Zelltest")
      expect(revoked.subject).to eq("BonID : accès retiré — Zelltest")
      [ suspended, reactivated, revoked ].each do |mail|
        expect(mail.from).to eq([ "noreply@verifyem.ht" ])
        expect(mail.text_part.body.to_s).to include("Bonjour")
        expect(mail.html_part.body.to_s).not_to include("translation missing")
      end
      expect(suspended.text_part.body.to_s).to include("Motif :", "Contrôle interne")
    end
  end

  describe "agent portal" do
    let!(:agent) { create(:user, :verified, partner: partner).tap { |u| u.add_role(:partner_agent) } }

    it "sends no code to a suspended agent (same reply as anyone)" do
      agent.update!(active: false)
      expect(CitizenOtpService).not_to receive(:new)
      post ajan_otp_sign_in_path(lang: "en"), params: { agent: { email: agent.email } }
      expect(response).to redirect_to(ajan_verify_otp_path(lang: "en"))
    end

    it "ends an open session once the agent is suspended" do
      code = nil
      allow_any_instance_of(CitizenOtpService).to receive(:generate!).and_wrap_original { |m, *a, **k| code = m.call(*a, **k) }
      post ajan_otp_sign_in_path, params: { agent: { email: agent.email } }
      post ajan_verify_otp_path, params: { otp: code }
      post ajan_oath_accept_path, params: { confirmed: "1" }
      get ajan_tablo_path
      expect(response).to have_http_status(:ok)

      agent.update!(active: false)
      get ajan_tablo_path(lang: "en")
      expect(response).to redirect_to(ajan_otp_sign_in_path(lang: "en"))
      expect(flash[:alert]).to eq("Your BonID access is suspended.")
      get ajan_tablo_path
      expect(response).to redirect_to(ajan_otp_sign_in_path(lang: "en"))
    end
  end

  describe "partner portal" do
    let(:admin) do
      create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
    end

    it "signs a suspended admin out" do
      sign_in admin, scope: :partner_admin
      get partner_portal_dashboard_path
      expect(response).to have_http_status(:ok)

      admin.update!(active: false)
      get partner_portal_dashboard_path(lang: "en")
      expect(response).to redirect_to(new_partner_admin_session_path(lang: "en"))
      expect(flash[:alert]).to eq("Your BonID access is suspended.")
    end
  end
end
