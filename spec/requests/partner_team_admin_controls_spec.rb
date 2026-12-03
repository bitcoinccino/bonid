# frozen_string_literal: true

require "rails_helper"

# Team page: Change role, last-admin guard, session state, pending invites,
# name fallback, and session resets.
RSpec.describe "Partner team admin controls", type: :request do
  let(:partner) do
    create(:partner, name: "Zelltest", sector: "fintech", department_sector: "fintech", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Fintech", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, first_name: "Ana", last_name: "Admin", guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end
  let!(:agent) do
    create(:user, :verified, partner: partner, first_name: "Paul", last_name: "Agent").tap { |u| u.add_role(:partner_agent) }
  end

  before { sign_in admin, scope: :partner_admin }

  def body = CGI.unescapeHTML(response.body)

  it "offers Change role with the Invite list (Admin for an agent; no supervisor in v1)" do
    get partner_portal_team_index_path(lang: "en")
    expect(body).to include('"key":"role"', %("url":"#{update_role_partner_portal_team_path(agent)}"), '["partner_admin","Admin')
    expect(body).not_to include('"partner_supervisor"')
  end

  it "changes the role, ends the member's sessions, and logs it" do
    expect {
      patch update_role_partner_portal_team_path(agent), params: { role: "partner_admin" }
    }.to change { agent.reload.staff_session_version }.by(1)
    expect(agent).to have_role(:partner_admin)
    expect(agent).not_to have_role(:partner_agent)
    expect(PartnerAuditLog.where(event: "team_member_role_changed").count).to eq(1)
  end

  it "refuses roles the Invite modal doesn't offer" do
    patch update_role_partner_portal_team_path(agent), params: { role: "partner_supervisor" }
    expect(agent.reload).to have_role(:partner_agent)
    expect(agent).not_to have_role(:partner_supervisor)
  end

  describe "at least one active Admin" do
    let!(:other_admin) do
      create(:user, partner: partner, first_name: "Bo", last_name: "Admin").tap { |u| u.add_role(:partner_admin) }
    end

    it "allows acting on an Admin while another active Admin remains" do
      patch update_role_partner_portal_team_path(other_admin), params: { role: "partner_agent" }
      expect(other_admin.reload).to have_role(:partner_agent)
    end

    it "blocks suspending, removing or demoting the last active Admin (backend)" do
      admin.update_column(:active, false) # the viewer can't count as the other Admin
      allow_any_instance_of(PartnerPortal::BaseController).to receive(:authenticate_partner_admin!)
      patch suspend_partner_portal_team_path(other_admin)
      expect(other_admin.reload).to be_active
      delete partner_portal_team_path(other_admin)
      expect(other_admin.reload.partner_id).to eq(partner.id)
      patch update_role_partner_portal_team_path(other_admin), params: { role: "partner_agent" }
      expect(other_admin.reload).to have_role(:partner_admin)
      expect(flash[:error]).to eq("At least one active Admin is required.")
    end
  end

  it "never shows the email as the name" do
    create(:user, partner: partner, first_name: nil, last_name: nil, email: "owner@zellus.ht").tap { |u| u.add_role(:partner_admin) }
    get partner_portal_team_index_path(lang: "en")
    expect(body).to include("Partner Admin")
    expect(body).not_to include("owner@zellus.ht")
  end

  it "shows Signed in while the session is open, and Signed out after a sign-out" do
    agent.update_columns(last_seen_at: 20.minutes.ago)
    get partner_portal_team_index_path(lang: "en")
    expect(body).to include("Signed in · about 20 minutes ago").or include("Signed in · 20 minutes ago")

    agent.update_columns(signed_out_at: 10.minutes.ago)
    get partner_portal_team_index_path(lang: "en")
    expect(body).to include("Signed out · 10 minutes ago")
    expect(body).not_to include("Signed in ·")
  end

  describe "pending invitations" do
    let!(:invitee) do
      create(:user, :verified, partner: partner, first_name: "Nia", last_name: "Invitee", bonid: "NI-1990-F-OU-P1111-ABC123",
                               invitation_sent_at: 2.days.ago, invitation_token: "x").tap { |u| u.add_role(:partner_agent) }
    end

    it "lists them above Members with masked BonID, role, sent and expiry, Resend and Cancel" do
      get partner_portal_team_index_path(lang: "en")
      expect(body).to include("Pending invitations", "NI-****-*-**-ABC123", "in 5 days", "Resend", "Cancel invite",
                              resend_invite_partner_portal_team_path(invitee), cancel_invite_partner_portal_team_path(invitee))
      expect(body.index("Pending invitations")).to be < body.index("tm-members-title")
      expect(body).not_to include("NI-1990")
    end

    it "resends with a new link" do
      expect {
        post resend_invite_partner_portal_team_path(invitee)
      }.to have_enqueued_mail(TeamMailer, :invitation)
      expect(invitee.reload.invitation_token).not_to eq("x")
      expect(invitee.invitation_sent_at).to be > 1.minute.ago
    end

    it "cancels: off the team, link dead, logged" do
      delete cancel_invite_partner_portal_team_path(invitee)
      invitee.reload
      expect(invitee.partner_id).to be_nil
      expect(invitee.invitation_token).to be_nil
      expect(invitee).not_to have_role(:partner_agent)
      expect(PartnerAuditLog.where(event: "team_invitation_cancelled").count).to eq(1)
    end

    it "expires links after 7 days" do
      raw, digest = Devise.token_generator.generate(User, :invitation_token)
      invitee.update_columns(invitation_token: digest, invitation_sent_at: 8.days.ago)
      get accept_team_invitation_path(invitation_token: raw)
      expect(response).to redirect_to(root_path)
    end
  end
end
