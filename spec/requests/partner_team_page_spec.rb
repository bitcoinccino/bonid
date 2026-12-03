# frozen_string_literal: true

require "rails_helper"

# Team page: one translated list with roles; fintech is not a bank.
RSpec.describe "Partner team page", type: :request do
  let(:partner) do
    create(:partner, name: "Zelltest", sector: "fintech", department_sector: "fintech", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Fintech", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, first_name: "Ana", last_name: "Admin", guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end
  before { sign_in admin, scope: :partner_admin }

  it "treats fintech as a standard partner, not a bank" do
    expect(GovernmentRoleConstants.roles_for("fintech").map { |r| r[:key] }).to eq(%w[partner_admin partner_agent partner_supervisor])
    expect(GovernmentRoleConstants.roles_for("commercial_bank").map { |r| r[:key] }).to include("bank_teller")
  end

  describe "last sign-in" do
    def member(**attrs)
      create(:user, :verified, partner: partner, **attrs).tap { |u| u.add_role(:partner_agent) }
    end

    it "shows Active now, a relative time, a date, or Never" do
      member(first_name: "Online", last_seen_at: 3.minutes.ago)
      member(first_name: "Earlier", last_seen_at: 2.hours.ago)
      member(first_name: "Old", last_seen_at: Time.zone.local(2026, 10, 5, 12))
      member(first_name: "Fresh", last_seen_at: nil, current_sign_in_at: nil)
      get partner_portal_team_index_path(lang: "fr")
      body = CGI.unescapeHTML(response.body)
      expect(body).to include("Dernière connexion", "En ligne", "il y a environ 2 heures", "05 oct. 2026", "Jamais")
      # The admin viewing the page is online, and nothing about IP or device
      expect(response.body.scan('class="tm-dot"').size).to eq(2)
      expect(body).not_to include("current_sign_in_ip")
    end

    it "never shows a suspended member as online" do
      member(first_name: "Paused", last_seen_at: 1.minute.ago, active: false)
      get partner_portal_team_index_path(lang: "en")
      expect(response.body.scan('class="tm-dot"').size).to eq(1) # only the admin
    end

    it "is updated by using the Partner Portal, at most every 5 minutes" do
      admin.update_column(:last_seen_at, 10.minutes.ago)
      get partner_portal_team_index_path
      expect(admin.reload.last_seen_at).to be > 1.minute.ago
      stamp = admin.last_seen_at
      get partner_portal_team_index_path
      expect(admin.reload.last_seen_at).to eq(stamp)
    end
  end

  it "lists members once, with their role, and no bank sections" do
    agent = create(:user, partner: partner, first_name: "Paul", last_name: "Agent").tap { |u| u.add_role(:partner_agent) }
    get partner_portal_team_index_path(lang: "fr")
    expect(response).to have_http_status(:ok)
    body = response.body
    expect(body).to include("Équipe", "Membres", "Ana Admin", "Paul Agent", "Administrateur", "Agent", "Vous")
    expect(body).to match(%r{</i>\s*Inviter\s*</button>})
    expect(body).not_to include("Inviter un membre")
    expect(body).not_to include("Ajan Bank", "Kesye", "Agent bancaire", "Caissier", "translation missing")
    expect(body).to include(suspend_partner_portal_team_path(agent), partner_portal_team_path(agent))
  end

  it "masks BonIDs and puts member actions behind one … button and a modal" do
    agent = create(:user, :verified, partner: partner, first_name: "Paul", last_name: "Agent", email: "paulagent@example.com",
                                     bonid: "PA-1988-M-OU-P8697-C56").tap { |u| u.add_role(:partner_agent) }
    get partner_portal_team_index_path(lang: "fr")
    body = CGI.unescapeHTML(response.body)
    expect(body).to include("PA-****-*-**-697C56", "ri-user-forbid-line")
    expect(body).to match(/p\*+t@example\.com/)
    expect(body).not_to include("PA-1988-M-OU-P8697-C56", "paulagent@example.com", "ri-pause-circle-line")
    # No icon buttons that act straight away (no button_to suspend in the row): one … per manageable row
    expect(response.body).not_to include(%(action="#{suspend_partner_portal_team_path(agent)}"))
    expect(response.body.scan('class="tm-icon-btn tm-more-btn"').size).to eq(1) # not on the admin's own row
    expect(body).to include('id="tmActionsModal"', "Suspendre", "Retirer", "Confirmer",
                            %("key":"suspend","url":"#{suspend_partner_portal_team_path(agent)}","method":"patch"),
                            %("key":"remove","url":"#{partner_portal_team_path(agent)}","method":"delete"))
    expect(body).not_to include("translation missing")
  end

  it "offers Reactivate (not Suspend) for a suspended member" do
    agent = create(:user, partner: partner, active: false).tap { |u| u.add_role(:partner_agent) }
    get partner_portal_team_index_path(lang: "en")
    body = CGI.unescapeHTML(response.body)
    expect(body).to include(%("key":"reactivate","url":"#{reactivate_partner_portal_team_path(agent)}"))
    expect(body).not_to include(%("key":"suspend","url":"#{suspend_partner_portal_team_path(agent)}"))
  end

  { "en" => "Members", "ht" => "Manm" }.each do |lang, heading|
    it "is translated (#{lang})" do
      get partner_portal_team_index_path(lang: lang)
      expect(response.body).to include(heading)
      expect(response.body).not_to include("translation missing")
    end
  end

  it "says when the admin is alone, with one invite action (the button)" do
    get partner_portal_team_index_path(lang: "en")
    expect(response.body).to include("Only you so far.", "Invite people with their verified BonID.")
    expect(response.body.scan('data-bs-target="#tmInviteModal"').size).to eq(1)
    expect(response.body).not_to include(%(href="#{new_partner_portal_team_path(lang: 'en')}"))
  end
end

RSpec.describe "Partner team invite flow", type: :request do
  let(:partner) do
    create(:partner, name: "Zelltest", sector: "fintech", department_sector: "fintech", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Fintech", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end
  before { sign_in admin, scope: :partner_admin }

  { "fr" => "Inviter un membre de l’équipe", "en" => "Invite a team member", "ht" => "Envite yon manm ekip" }.each do |lang, title|
    it "shows the invite page in #{lang}" do
      get new_partner_portal_team_path(lang: lang)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(CGI.escapeHTML(title), 'placeholder="Ex: 697XDS"', 'maxlength="6"', "tm-lookup-submit", "Powered by")
      expect(response.body).not_to include("translation missing", "A3F-B2C", %(class="tm-back"), "BonGouv</strong>")
    end
  end

  it "confirms a verified person with translated roles, agent preselected" do
    person = create(:user, :verified)
    post lookup_partner_portal_team_index_path(lang: "fr"), params: { bonid: person.bonid.delete("-").last(6) }
    expect(response).to have_http_status(:ok)
    body = CGI.unescapeHTML(response.body)
    expect(body).to include("Confirmer l’invitation", person.full_name, "Administrateur", "Agent", "Envoyer l’invitation")
    expect(body).not_to include("Superviseur")
    expect(body).to match(/id="role_partner_agent"[^>]*checked/)
    expect(body).not_to include("Ajan Bank", "translation missing")
  end

  it "translates the not-found message" do
    post lookup_partner_portal_team_index_path(lang: "fr"), params: { bonid: "ZZZZZZ" }
    expect(CGI.unescapeHTML(response.body)).to include("Personne n’a le BonID « ZZZZZZ »")
  end
end

RSpec.describe "Team invite: where each role signs in", type: :request do
  let(:partner) do
    create(:partner, name: "Zelltest", sector: "fintech", department_sector: "fintech", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Fintech", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end

  it "says on the confirm page which portal each role uses" do
    sign_in admin, scope: :partner_admin
    person = create(:user, :verified)
    post lookup_partner_portal_team_index_path(lang: "en"), params: { bonid: person.bonid.delete("-").last(6) }
    body = CGI.unescapeHTML(response.body)
    expect(body).to include("Signs in to the Partner Portal with a password", "Signs in to the Agent portal with an email code")
  end

  # Invite through the service, then give the invitee a token we know
  # (the service only emails the raw one).
  def invite(role)
    person = create(:user, :verified, password: "invitedpass1", password_confirmation: "invitedpass1")
    result = TeamInvitationService.call(partner: partner, bonid: person.bonid.delete("-").last(6), role: role, invited_by: admin)
    expect(result).to be_success
    raw, digested = Devise.token_generator.generate(User, :invitation_token)
    person.reload.update!(invitation_token: digested)
    [ person, raw ]
  end

  it "sends an accepted agent to the Agent portal sign-in" do
    person, raw = invite("partner_agent")
    put team_invitation_accept_path, params: { invitation_token: raw, user: { password: "" } }
    expect(response.location).to include(ajan_otp_sign_in_path)
    expect(person.reload.invitation_accepted_at).to be_present
  end

  { "fr" => [ "Accepter l'invitation", "Vous avez déjà un compte BonID" ],
    "en" => [ "Accept the invitation", "You already have a BonID account" ],
    "ht" => [ "Aksepte Envitasyon", "Ou gen deja yon kont BonID" ] }.each do |lang, texts|
    it "shows the acceptance page in the sign-in look (#{lang})" do
      _person, raw = invite("partner_agent")
      get accept_team_invitation_path(invitation_token: raw, lang: lang)
      expect(response).to have_http_status(:ok)
      body = CGI.unescapeHTML(response.body)
      expect(body).to include("citizen-auth", "login-card", "auth-lang-toggle", "Zelltest", *texts)
      expect(body).not_to include("translation missing")
    end
  end

  it "says a bad link is invalid, in the page language" do
    get accept_team_invitation_path(invitation_token: "nope", lang: "fr")
    follow_redirect!
    expect(CGI.unescapeHTML(response.body)).to include("Ce lien d'invitation est invalide")
  end

  it "emails the invitation in the invitee's language, with the link in it" do
    person = create(:user, :verified, preferred_locale: "fr")
    mail = TeamMailer.invitation(user: person, partner: partner, role: "partner_agent", token: "tok123")
    expect(mail.subject).to eq("BonID : invitation d'équipe — Zelltest (Agent)")
    text = mail.text_part.body.to_s
    expect(text).to include("Bonjour", "Zelltest", "invitation_token=tok123", "lang=fr")
    expect(mail.html_part.body.to_s).not_to include("translation missing")
  end

  it "opens the invite steps in a modal on the Team page" do
    sign_in admin, scope: :partner_admin
    get partner_portal_team_index_path(lang: "en")
    expect(response.body).to include('data-bs-target="#tmInviteModal"', 'id="tmInviteModal"', '<turbo-frame id="team_invite"',
                                     %(data-invite-url="#{new_partner_portal_team_path(lang: 'en')}"))
    get new_partner_portal_team_path(lang: "en")
    expect(response.body).to include('<turbo-frame id="team_invite"', "tm-lookup-input")
  end

  it "sends the invitation outside the modal frame" do
    sign_in admin, scope: :partner_admin
    person = create(:user, :verified)
    post lookup_partner_portal_team_index_path(lang: "en"), params: { bonid: person.bonid.delete("-").last(6) }
    expect(response.body).to include('data-turbo-frame="_top"')
    # Employee ID and free-text office were never used; not asked any more
    expect(response.body).not_to include('name="employee_id"', 'name="office_code"', "Assignment details")
  end

  it "logs every invite lookup in the security log, free of charge" do
    sign_in admin, scope: :partner_admin
    person = create(:user, :verified)
    balance = partner.reload.credit_balance
    expect {
      post lookup_partner_portal_team_index_path(lang: "en"), params: { bonid: person.bonid.delete("-").last(6) }
    }.to change { PartnerAuditLog.where(partner: partner, event: "team_invite_lookup").count }.by(1)
    expect(partner.reload.credit_balance).to eq(balance)
    log = PartnerAuditLog.where(event: "team_invite_lookup").last
    expect(log.metadata).to include("result" => "found", "matched_user_id" => person.id, "looked_up_by_id" => admin.id)
  end

  it "ignores wildcards instead of matching whoever comes first" do
    sign_in admin, scope: :partner_admin
    create(:user, :verified)
    post lookup_partner_portal_team_index_path(lang: "en"), params: { bonid: "%%%%%%" }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).not_to include(%(class="tm-person-name"))
    expect(TeamInvitationService.search("%")).to be_empty
  end

  it "asks for the birth year when several BonIDs end with the code, and never guesses" do
    sign_in admin, scope: :partner_admin
    a = create(:user, :verified, bonid: "MO-1968-M-OUEST-P-77AB12")
    b = create(:user, :verified, bonid: "MO-1991-F-OUEST-P-77AB12")
    expect(TeamInvitationService.find_by_suffix("77AB12")).to be_nil

    post lookup_partner_portal_team_index_path(lang: "fr"), params: { bonid: "77ab12" }
    expect(response).to have_http_status(:unprocessable_entity)
    body = CGI.unescapeHTML(response.body)
    expect(body).to include("Plusieurs BonID se terminent", 'name="birth_year"')
    expect(body).not_to include(%(class="tm-person-name"), a.bonid, b.bonid)

    post lookup_partner_portal_team_index_path(lang: "fr"), params: { bonid: "77AB12", birth_year: "1991" }
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(%(class="tm-person-name"), %(value="#{b.bonid}"))
  end

  it "sends an accepted admin to the Partner Portal" do
    person, raw = invite("partner_admin")
    put team_invitation_accept_path, params: { invitation_token: raw, user: { password: "" } }
    expect(response.location).to include("/partner_portal")
    expect(person.reload.invitation_accepted_at).to be_present
    # Signed in to the Partner Portal itself, not just redirected there
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("partner_admins/sign_in")
  end

  # Opening the link in a browser where someone else is signed in (here the
  # inviting admin) used to stack a second sign-in on their session and
  # overflow the session cookie. The invitee gets a fresh session instead.
  it "starts a clean session for the invitee, keeping only the language" do
    sign_in admin, scope: :partner_admin
    person, raw = invite("partner_agent")
    get accept_team_invitation_path(invitation_token: raw, lang: "fr")
    put team_invitation_accept_path(lang: "fr"), params: { invitation_token: raw, user: { password: "" } }
    expect(session["warden.user.partner_admin.key"]).to be_nil
    expect(session["warden.user.user.key"]).to be_nil
    expect(session[:lang] || session["lang"]).to eq("fr")
    get partner_portal_team_index_path
    expect(response).to redirect_to(%r{partner_admins/sign_in})
  end
end

RSpec.describe "Team invite: supervisors hidden in v1", type: :request do
  let(:partner) do
    create(:partner, name: "Banque Test", sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Bank", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end
  before { sign_in admin, scope: :partner_admin }

  it "doesn't offer supervisor roles on the confirm page" do
    person = create(:user, :verified)
    post lookup_partner_portal_team_index_path(lang: "en"), params: { bonid: person.bonid.delete("-").last(6) }
    expect(response.body).to include('id="role_bank_teller"', 'id="role_partner_admin"')
    expect(response.body).not_to include('id="role_bank_supervisor"', 'id="role_partner_supervisor"')
  end

  it "refuses a supervisor invite sent directly" do
    person = create(:user, :verified)
    expect {
      post partner_portal_team_index_path(lang: "en"), params: { bonid: person.bonid.delete("-").last(6), role: "bank_supervisor" }
    }.not_to change { person.reload.roles.count }
    expect(flash[:error]).to include("isn’t valid")
  end
end
