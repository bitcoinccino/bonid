# frozen_string_literal: true

require "rails_helper"

# Agent Portal pages after sign-in, in Kreyòl, French and English, plus the
# navbar language switch (saved as the agent's preferred_locale).
RSpec.describe "Agent Portal languages", type: :request do
  let(:partner) do
    create(:partner, name: "Zelltest", sector: "fintech", department_sector: "fintech", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, description: "Fintech", contact_person: "Jean", phone_number: "+50912345678",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let!(:agent) { create(:user, :verified, partner: partner, preferred_locale: "ht").tap { |u| u.add_role(:partner_agent) } }

  def sign_in_agent
    code = nil
    allow_any_instance_of(CitizenOtpService).to receive(:generate!).and_wrap_original { |m, *a, **k| code = m.call(*a, **k) }
    post ajan_otp_sign_in_path, params: { agent: { email: agent.email } }
    post ajan_verify_otp_path, params: { otp: code }
  end

  def body = CGI.unescapeHTML(response.body)

  it "shows the oath in the agent's language, with the language switch" do
    sign_in_agent
    get ajan_oath_path(lang: "fr")
    expect(body).to include("Serment de l'agent BonID", "Intégrité et honnêteté", "Signer et continuer", "pp-lang-toggle")
    expect(body).not_to include("translation missing", "Siyen ak kontinye")

    get ajan_oath_path(lang: "en")
    expect(body).to include("BonID agent oath", "Data privacy", "Refuse and sign out")
  end

  {
    "fr" => [ "Vérifier un citoyen", "Scans aujourd'hui", "Analytique", "Changer d'e-mail", "Scanner un BonID" ],
    "en" => [ "Verify a citizen", "Scans today", "Analytics", "Change email", "Scan BonID" ],
    "ht" => [ "Verifye Sitwayen", "Eskanaj Jodi a", "Analitik", "Chanje Imel", "Eskane BonID" ]
  }.each do |lang, (scan_card, metric, stats_nav, settings_card, manual)|
    it "renders every page in #{lang}" do
      sign_in_agent
      post ajan_oath_accept_path, params: { confirmed: "1" }

      get ajan_tablo_path(lang: lang)
      expect(response).to have_http_status(:ok)
      expect(body).to include(scan_card, stats_nav, "Powered by")
      expect(body).not_to include(metric) # "Scans today" is on Analytics only

      get ajan_analytics_path(lang: lang)
      expect(response).to have_http_status(:ok)
      expect(body).to include(metric)
      get ajan_settings_path(lang: lang)
      expect(body).to include(settings_card, "Kreyòl Ayisyen")
      # The scan card is the Partner Portal's (scan first, camera in the card),
      # and it's the only scan entry: no separate Scan link in the sidebar.
      # The old camera page redirects to the card with the camera open.
      get ajan_tablo_path(lang: lang)
      expect(body).to include(manual, 'data-lookup-modal-open-camera-value="false"')
      expect(body).not_to include(%(href="#{ajan_tablo_path(scan: 1, lang: lang)}"))
      expect(response.body).to include(%(data-lookup-modal-url-value="#{ajan_bonid_lookups_path}"))
      get ajan_tablo_path(scan: 1, lang: lang)
      expect(response.body).to include('data-lookup-modal-open-camera-value="true"')
      get ajan_scans_path(lang: lang)
      expect(response).to redirect_to(ajan_tablo_path(scan: 1, lang: lang))

      [ ajan_tablo_path(lang: lang), ajan_analytics_path(lang: lang), ajan_settings_path(lang: lang) ].each do |path|
        get path
        expect(response.body).not_to include("translation missing"), path
      end
    end
  end

  it "marks the agent as seen for the Team page" do
    sign_in_agent
    post ajan_oath_accept_path, params: { confirmed: "1" }
    agent.update_column(:last_seen_at, 1.hour.ago)
    get ajan_tablo_path
    expect(agent.reload).to be_online
  end

  it "saves the language from the navbar switch and from Settings" do
    sign_in_agent
    post ajan_oath_accept_path, params: { confirmed: "1" }

    get ajan_tablo_path(lang: "en")
    expect(agent.reload.preferred_locale).to eq("ht") # a plain ?lang= link doesn't save

    get ajan_tablo_path(lang: "fr", remember_lang: 1)
    expect(response.location).not_to include("remember_lang")
    expect(agent.reload.preferred_locale).to eq("fr")

    patch ajan_settings_path, params: { user: { preferred_locale: "en" } }
    expect(agent.reload.preferred_locale).to eq("en")
    follow_redirect!
    # The agent layout shows flash toasts (it never did before)
    expect(body).to include("bonid-toast-success", "Language saved.")
  end

  describe "Analytics" do
    let(:citizen) { create(:user, :verified, bonid: "DL-1988-M-OU-P8697-C56") }
    let(:sub) { citizen.identity_submissions.approved.first.tap { |s| s.update_column(:bonid, citizen.bonid) } }

    def scan!(manual:, at:)
      QrScan.create!(identity_submission: sub, partner: partner, verified_by: "Partner", manual: manual, scanned_at: at, created_at: at)
    end

    before do
      allow_any_instance_of(QrScan).to receive(:set_geo_info)
      sign_in_agent
      post ajan_oath_accept_path, params: { confirmed: "1" }
    end

    it "masks BonIDs, shows all 14 days, and filters QR / manual" do
      scan!(manual: false, at: 3.days.ago)
      scan!(manual: true, at: 1.hour.ago)
      get ajan_analytics_path(lang: "fr")
      expect(body).to include("Activité des vérifications", "DL-****-*-**-697C56", "an-pill--manual")
      expect(body).not_to include("DL-1988-M-OU-P8697-C56", "1988")
      expect(response.body.scan('class="an-col"').size).to eq(14)

      get ajan_analytics_path(lang: "fr", mode: "manual")
      expect(response.body.scan('class="an-tr" role="row"').size).to eq(1)
      expect(response.body).to include('class="an-filter is-active"', "an-pill--manual")
      get ajan_analytics_path(lang: "fr", mode: "qr")
      expect(response.body.scan('class="an-tr" role="row"').size).to eq(1)
      expect(response.body).not_to include('class="an-pill an-pill--manual"')
    end

    it "shows who did each scan, and You for the agent's own" do
      scan!(manual: false, at: 2.hours.ago).update_column(:metadata, { "staff_id" => agent.id, "staff_name" => agent.full_name })
      scan!(manual: false, at: 1.hour.ago).update_column(:metadata, { "staff_id" => 999_999, "staff_name" => "Marie Joseph" })
      get ajan_analytics_path(lang: "fr")
      expect(body).to include(%(class="an-td-agent is-mine"), "Vous", "Marie Joseph")
    end

    it "filters to the agent's own scans" do
      scan!(manual: false, at: 2.hours.ago).update_column(:metadata, { "staff_id" => agent.id, "staff_name" => agent.full_name })
      scan!(manual: false, at: 1.hour.ago).update_column(:metadata, { "staff_id" => 999_999, "staff_name" => "Marie Joseph" })
      get ajan_analytics_path(lang: "fr", mode: "mine")
      expect(response.body.scan('class="an-tr" role="row"').size).to eq(1)
      expect(body).to include("Vous", 'class="an-filter is-active"')
      expect(body).not_to include("Marie Joseph")
    end

    it "marks typed lookups the agent confirmed on the photo" do
      scan!(manual: true, at: 2.hours.ago).update_column(:metadata, { "via" => "manual", "confirmed_at" => Time.current.iso8601 })
      scan!(manual: true, at: 1.hour.ago).update_column(:metadata, { "via" => "manual" })
      get ajan_analytics_path(lang: "fr")
      expect(response.body.scan('class="an-pill-sub"').size).to eq(1)
      expect(body).to include("Photo")
    end

    it "lists failed attempts and mismatches, without charging or adding scans" do
      LookupAttemptLog.record!(partner: partner, staff: agent, input: "zz-999xxx", via: "manual", status: :not_found)
      LookupAttemptLog.record!(partner: partner, staff: agent, input: "x", via: "manual", status: :multiple_matches) # a step, not a failure
      PartnerAuditLog.log!(partner, agent, "identity_mismatch", { bonid: citizen.bonid, citizen_name: citizen.full_name, staff_id: agent.id, staff_name: agent.full_name })
      expect(QrScan.count).to eq(0)

      get ajan_analytics_path(lang: "fr")
      expect(body).to include("•••••• 999XXX", "Code introuvable", "Introuvable", "Non concordant", "DL-****-*-**-697C56")
      expect(body).not_to include("DL-1988")
      expect(response.body.scan('class="an-tr an-tr--attempt" role="row"').size).to eq(2)

      get ajan_analytics_path(lang: "fr", mode: "qr")
      expect(response.body).not_to include("an-tr--attempt\"")
    end

    it "logs a failed typed lookup in the security log: no scan, no charge" do
      balance = partner.reload.credit_balance
      expect {
        post ajan_bonid_lookups_path(format: :turbo_stream), params: { bonid_lookup: { bonid: "zz9q7w" } }
      }.to change { PartnerAuditLog.where(partner: partner, event: "lookup_failed").count }.by(1)
      expect(QrScan.count).to eq(0)
      expect(partner.reload.credit_balance).to eq(balance)
      log = PartnerAuditLog.where(event: "lookup_failed").last
      expect(log.metadata).to include("via" => "manual", "attempted" => "ZZ9Q7W", "staff_id" => agent.id, "status" => "not_found")
    end

    # Evening scans in Haiti are already the next day in UTC
    it "puts each scan on its Haiti date in the chart" do
      scan!(manual: false, at: Time.zone.now.beginning_of_day - 2.days + 22.hours)
      get ajan_analytics_path(lang: "en")
      day = I18n.l(Time.zone.today - 2, format: "%d %b", locale: :en)
      expect(body).to include("<tr><td>#{day}</td><td>1</td></tr>")
    end

    it "only turns mismatches red when there are some" do
      get ajan_analytics_path(lang: "en")
      expect(response.body).not_to include("an-kpi-num an-kpi-num--alert")
      PartnerAuditLog.log!(partner, agent, "identity_mismatch", {})
      get ajan_analytics_path(lang: "en")
      expect(response.body).to include("an-kpi-num an-kpi-num--alert")
    end
  end

  it "sends the sign-in code email in the agent's saved language" do
    agent.update_column(:preferred_locale, "fr")
    mail = Ajan::AjanMailer.with(user: agent, otp: "123456").otp_login
    expect(mail.subject).to eq("Portail Agent : votre code de connexion")
    expect(mail.text_part.body.to_s).to include("Bonjour", "123456", "support@verifyem.ht")
    expect(mail.html_part.body.to_s).not_to include("translation missing")
  end
end
