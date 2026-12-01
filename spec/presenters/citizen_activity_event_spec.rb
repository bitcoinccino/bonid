# frozen_string_literal: true

require "rails_helper"

# These specs exercise the presenter in isolation so we can catch the
# "mixed info" class of bugs — e.g. a scan row being colored like a
# transaction, a session event claiming :administrative, or a
# transaction's detail rows leaking into a consent.
#
# We use lightweight stand-ins (Struct / OpenStruct) for source records
# so each example is fast and independent of database schema drift.

RSpec.describe CitizenActivityEvent do
  include ActiveSupport::Testing::TimeHelpers

  # Copy is localized; these examples pin the Kreyòl wording (the default
  # citizen portal language).
  around { |ex| I18n.with_locale(:ht) { ex.run } }

  let(:now) { Time.zone.local(2026, 4, 16, 14, 32) }

  # ------------------------------------------------------------
  # Helpers: lightweight record stand-ins
  # ------------------------------------------------------------
  def partner(name: "Bank Popilè", sector: "banking")
    OpenStruct.new(name: name, sector: sector)
  end

  def qr_scan_record(manual: false, city: "Pòtoprens", department_name: "Ouest")
    dept = department_name ? OpenStruct.new(name: department_name) : nil
    OpenStruct.new(manual: manual, city: city, department: dept)
  end

  def scan_log(overrides = {})
    OpenStruct.new({
      organization: "Bank Popilè",
      partner:      partner,
      qr_scan:      qr_scan_record,
      city:         "Pòtoprens",
      country:      "HT",
      region:       "Ouest",
      scanned_at:   now,
      created_at:   now
    }.merge(overrides))
  end

  def consent_grant(overrides = {})
    cg = OpenStruct.new({
      partner:           partner(name: "Zellus"),
      status:            "approved",
      requested_scopes:  %w[identity address],
      granted_scopes:    %w[identity],
      audit_log:         nil,
      created_at:        now - 2.days,
      granted_at:        now - 2.days,
      revoked_at:        nil,
      expires_at:        now + 30.days,
      last_accessed_at:  now - 1.hour,
      access_count:      3
    }.merge(overrides))
    # The fallback path calls cg.status_theme — provide a minimal one.
    def cg.status_theme; { css: "success" }; end
    cg
  end

  def transaction_consent(overrides = {})
    OpenStruct.new({
      partner:          partner(name: "MonCash"),
      status:           "approved",
      amount:           5_000.0,
      currency:         "HTG",
      transaction_type: "payment",
      description:      "Peman sèvis elektrik",
      reference_id:     "REF-123",
      created_at:       now - 1.hour,
      decided_at:       now - 30.minutes,
      expires_at:       now + 10.minutes
    }.merge(overrides))
  end

  def service_application(overrides = {})
    sa = OpenStruct.new({
      partner:            partner(name: "DGI"),
      partner_schema:     OpenStruct.new(name: "Deklarasyon Revni"),
      status:             "submitted",
      verification_code:  "VER-999",
      paid:               true,
      submitted_at:       now - 3.days,
      reviewed_at:        nil,
      updated_at:         now - 3.days,
      rejection_reason:   nil,
      id:                 42
    }.merge(overrides))
    # Rails URL helpers call .to_param
    def sa.to_param; id.to_s; end
    sa
  end

  def citizen_session(overrides = {})
    OpenStruct.new({
      created_at:    now,
      ip_address:    "190.115.190.1",
      user_agent:    "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)",
      city:          "Pòtoprens",
      country:       "HT",
      login_source:  "citizen_portal",
      device_type:   "mobile",
      new_device?:   false
    }.merge(overrides))
  end

  # ------------------------------------------------------------
  # Shape invariants — make sure each factory produces the right
  # kind and the right category. This is the exact class of bug
  # the user reported: a row showing up in the wrong tab/category.
  # ------------------------------------------------------------
  describe "kind/category invariants" do
    it "qr_scan → kind :scan, category :security" do
      ev = described_class.from_qr_scan(scan_log)
      expect(ev.kind).to eq(:scan)
      expect(ev.category).to eq(:security)
    end

    it "consent_grant → kind :consent, category :administrative" do
      ev = described_class.events_from_consent_grant(consent_grant).first
      expect(ev.kind).to eq(:consent)
      expect(ev.category).to eq(:administrative)
    end

    it "transaction_consent → kind :transaction, category :financial" do
      ev = described_class.from_transaction_consent(transaction_consent)
      expect(ev.kind).to eq(:transaction)
      expect(ev.category).to eq(:financial)
    end

    it "service_application → kind :application, category :administrative" do
      ev = described_class.from_service_application(service_application)
      expect(ev.kind).to eq(:application)
      expect(ev.category).to eq(:administrative)
    end

    it "citizen_session → kind :session, category :security" do
      ev = described_class.from_session(citizen_session)
      expect(ev.kind).to eq(:session)
      expect(ev.category).to eq(:security)
    end
  end

  # ------------------------------------------------------------
  # from_qr_scan
  # ------------------------------------------------------------
  describe ".events_from_identity_update" do
    def update_sub(status:, reason: "name_change")
      OpenStruct.new(reason: reason, created_at: now - 2.days, updated_at: now, verified_at: now,
                     status_approved?: status == "approved", status_rejected?: status == "rejected")
    end

    it "logs sent, then updated, as plain lines with no link or trailing dot" do
      events = described_class.events_from_identity_update(update_sub(status: "approved"))
      expect(events.map(&:title)).to eq([ "Mizajou voye: chanjman non", "BonID mete ajou: chanjman non" ])
      expect(events.map(&:deep_link)).to all(be_nil)
      expect(events.first.title_html).not_to include("activity-loc")
    end

    it "logs a refused renewal" do
      events = described_class.events_from_identity_update(update_sub(status: "rejected", reason: "expired"))
      expect(events.last.title).to eq("Mizajou refize: renouvèlman")
    end
  end

  describe "deep links" do
    it "has none on lookups and scans (the row already shows everything)" do
      ev = described_class.from_qr_scan(scan_log)
      expect(ev.deep_link).to be_nil
      expect(ev.deep_link_label).to be_nil
    end

    it "offers a one-word action where the citizen can act" do
      expect(described_class.events_from_consent_grant(consent_grant).first.deep_link_label).to eq("Jere")
      expect(described_class.from_transaction_consent(transaction_consent).deep_link_label).to eq("Wè")
    end
  end

  describe ".from_qr_scan" do
    it "uses the QR icon for camera scans and mentions the partner + location" do
      ev = described_class.from_qr_scan(scan_log)
      expect(ev.icon).to eq("ri-qr-scan-2-line")
      expect(ev.title).to include("Bank Popilè")
      expect(ev.title).to include("eskane kòd QR ou")
      expect(ev.title).to include("Pòtoprens")
    end

    it "uses the keyboard icon and '(manyèl)' title when the scan was entered manually" do
      log = scan_log(qr_scan: qr_scan_record(manual: true))
      ev = described_class.from_qr_scan(log)
      expect(ev.icon).to eq("ri-search-line")
      expect(ev.title).to include("tcheke BonID ou")
      expect(ev.title).not_to include("QR")
    end

    it "names the partner, never the internet provider of the scanner's IP" do
      log = scan_log(organization: "Comcast Cable Communications", partner: partner(name: "Digicel"))
      ev = described_class.from_qr_scan(log)
      expect(ev.title).to include("Digicel")
      expect(ev.title).not_to include("Comcast")
      expect(ev.details.to_h["Patnè"]).to eq("Digicel")
    end

    it "names the region abroad when there's no Haitian department" do
      log = scan_log(qr_scan: qr_scan_record(city: "Pembroke Pines", department_name: nil),
                     city: "Pembroke Pines", region: "Florida", country: "US")
      expect(described_class.from_qr_scan(log).title).to include("Pembroke Pines, FL")
    end

    it "renders the partner name bold and the place lighter" do
      log = scan_log(qr_scan: qr_scan_record(manual: true, city: "Pembroke Pines", department_name: nil),
                     partner: partner(name: "Zèllus"), region: "Florida", country: "US")
      html = described_class.from_qr_scan(log).title_html
      expect(html).to include(%(<strong class="activity-org-name">Zèllus</strong> tcheke BonID ou))
      expect(html).to include(%(<span class="activity-loc"> · Pembroke Pines, FL</span>))
    end

    it "carries the partner's logo when it has one" do
      logo = OpenStruct.new(attached?: true)
      with_logo = scan_log(partner: OpenStruct.new(name: "Digicel", logo: logo))
      expect(described_class.from_qr_scan(with_logo).org_logo).to eq(logo)

      without = scan_log(partner: OpenStruct.new(name: "Digicel", logo: OpenStruct.new(attached?: false)))
      expect(described_class.from_qr_scan(without).org_logo).to be_nil
    end

    it "uses the officer's agency when the scan came from an officer" do
      agency = partner(name: "PNH")
      log = scan_log(organization: "Digicel Haiti", partner: nil, officer: OpenStruct.new(partner: agency))
      expect(described_class.from_qr_scan(log).title).to include("PNH")
    end

    it "says 'a partner' when no partner is known, still not the provider" do
      log = scan_log(organization: "Comcast Cable Communications", partner: nil)
      ev = described_class.from_qr_scan(log)
      expect(ev.title).not_to include("Comcast")
      expect(ev.title).to start_with("Yon patnè")
    end

    it "populates scan detail rows with partner/sector/method/location/date" do
      ev = described_class.from_qr_scan(scan_log)
      labels = ev.details.map(&:first)
      expect(labels).to include("Patnè", "Sektè", "Metòd", "Komin", "Depatman", "Peyi", "Dat egzak")
      expect(ev.details.to_h["Metòd"]).to eq("QR (eskan)")
    end

    it "does not leak consent-shaped detail rows (guard against mixed info)" do
      ev = described_class.from_qr_scan(scan_log)
      labels = ev.details.map(&:first)
      expect(labels).not_to include("Aksè bay", "Aksè mande", "Montan", "Kòd verifikasyon")
    end
  end

  # ------------------------------------------------------------
  # events_from_consent_grant
  # ------------------------------------------------------------
  describe ".events_from_consent_grant" do
    context "when audit_log is blank" do
      it "falls back to a single state-derived event with approved title + shield icon" do
        events = described_class.events_from_consent_grant(consent_grant)
        expect(events.size).to eq(1)
        ev = events.first
        expect(ev.icon).to eq("ri-lock-unlock-line")
        expect(ev.title).to start_with("Zellus")
        expect(ev.title).to include("gen aksè a enfòmasyon ou kounye a")
        expect(ev.title_html).to include(%(<strong class="activity-org-name">Zellus</strong>))
      end

      it "switches title + icon per status" do
        {
          "revoked" => { icon: "ri-lock-line",           phrase: "pa gen aksè a enfòmasyon ou ankò" },
          "pending" => { icon: "ri-hourglass-line",      phrase: "mande aksè a enfòmasyon ou" },
          "expired" => { icon: "ri-calendar-close-line", phrase: "aksè a fini" }
        }.each do |status, expected|
          ev = described_class.events_from_consent_grant(consent_grant(status: status)).first
          expect(ev.icon).to eq(expected[:icon]), "wrong icon for #{status}"
          expect(ev.title).to include(expected[:phrase]), "wrong title for #{status}"
        end
      end

      it "shows granted scopes (truncated) in the subtitle" do
        cg = consent_grant(granted_scopes: %w[identity address phone email])
        ev = described_class.events_from_consent_grant(cg).first
        expect(ev.subtitle).to start_with("Sa l ka wè:")
        expect(ev.subtitle).to end_with("…") # > 3 scopes triggers the ellipsis
      end

      it "populates consent detail rows with scopes and timestamps" do
        ev   = described_class.events_from_consent_grant(consent_grant).first
        rows = ev.details.to_h
        expect(rows["Patnè"]).to eq("Zellus")
        expect(rows["Aksè mande"]).to eq("identity, address")
        expect(rows["Aksè bay"]).to eq("identity")
        expect(rows["Kantite aksè"]).to eq("3")
        expect(rows.keys).to include("Premye konsantman", "Bay an dènye", "Ekspire", "Dènye aksè patnè")
      end

      it "drops blank rows (no 'Revoke an dènye' when it never happened)" do
        ev = described_class.events_from_consent_grant(consent_grant).first
        expect(ev.details.map(&:first)).not_to include("Revoke an dènye")
      end
    end

    context "when audit_log has entries" do
      let(:audit) {
        {
          "2026-04-15T10:43:06-04:00" => { "actor" => "system", "action" => "granted",
                                            "status" => "approved",
                                            "details" => { "scopes" => %w[openid profile email] } },
          "2026-04-15T17:35:47-04:00" => { "actor" => "system", "action" => "revoked",
                                            "status" => "revoked",
                                            "details" => { "reason" => "Citizen revoked from dashboard" } },
          "2026-04-28T17:56:25-04:00" => { "actor" => "system", "action" => "granted",
                                            "status" => "approved",
                                            "details" => { "scopes" => %w[openid profile email] } }
        }
      }

      it "fans out one event per audit entry, ordered ascending by timestamp" do
        events = described_class.events_from_consent_grant(consent_grant(audit_log: audit))
        expect(events.size).to eq(3)
        expect(events.map(&:timestamp).map(&:to_s)).to eq(events.map(&:timestamp).sort.map(&:to_s))
        expect(events.map(&:title)).to eq([
          "Zellus gen aksè a enfòmasyon ou kounye a",
          "Zellus pa gen aksè a enfòmasyon ou ankò",
          "Zellus gen aksè a enfòmasyon ou kounye a"
        ])
      end

      it "collapses status_change rows that mirror an explicit grant/revoke at the same second" do
        audit_with_dupe = audit.merge(
          "2026-04-28T17:56:25-04:00" => { "action" => "granted",
                                            "status" => "approved",
                                            "details" => { "scopes" => %w[openid] }, "actor" => "system" }
        )
        # A separate status_change at the same second should be folded out:
        audit_with_dupe[Time.iso8601("2026-04-28T17:56:25-04:00").iso8601] = audit_with_dupe.delete("2026-04-28T17:56:25-04:00")
        events = described_class.events_from_consent_grant(consent_grant(audit_log: audit_with_dupe))
        expect(events.map(&:title)).not_to include(a_string_including("→"))
      end

      it "skips soft_delete entries (admin-only)" do
        a = audit.merge("2026-04-29T09:00:00-04:00" => { "action" => "soft_delete", "actor" => "admin" })
        events = described_class.events_from_consent_grant(consent_grant(audit_log: a))
        expect(events.size).to eq(3) # soft_delete dropped
      end
    end
  end

  # ------------------------------------------------------------
  # from_transaction_consent
  # ------------------------------------------------------------
  describe ".from_transaction_consent" do
    it "shows the approved-amount title with formatted amount + partner" do
      ev = described_class.from_transaction_consent(transaction_consent)
      expect(ev.icon).to eq("ri-checkbox-circle-line")
      expect(ev.title).to include("MonCash")
      expect(ev.title).to include("5,000 HTG")
      expect(ev.title).to start_with("MonCash: demann aksepte · ")
    end

    it "uses 'Ou refize' for denied and 'mande otorizasyon' for pending" do
      denied  = described_class.from_transaction_consent(transaction_consent(status: "denied"))
      pending = described_class.from_transaction_consent(transaction_consent(status: "pending"))
      expect(denied.title).to include("demann refize")
      expect(pending.title).to include("mande otorizasyon ou")
    end

    it "omits the currency when amount is blank/zero" do
      ev = described_class.from_transaction_consent(transaction_consent(amount: 0))
      expect(ev.title).not_to include("HTG")
    end

    it "populates transaction detail rows with money + reference + dates" do
      ev = described_class.from_transaction_consent(transaction_consent)
      rows = ev.details.to_h
      expect(rows["Patnè"]).to eq("MonCash")
      expect(rows["Montan"]).to eq("5,000 HTG")
      expect(rows["Kalite"]).to eq("Payment")
      expect(rows["Deskripsyon"]).to eq("Peman sèvis elektrik")
      expect(rows["Referans"]).to eq("REF-123")
    end

    it "never returns consent-only fields (guard against mixed info)" do
      ev = described_class.from_transaction_consent(transaction_consent)
      expect(ev.details.map(&:first)).not_to include("Aksè bay", "Aksè mande", "Kòd verifikasyon")
    end
  end

  # ------------------------------------------------------------
  # from_service_application
  # ------------------------------------------------------------
  describe ".from_service_application" do
    it "uses a status-appropriate title per state" do
      {
        "draft"        => "bouyon",
        "submitted"    => "demann voye",
        "under_review" => "ap egzamine",
        "approved"     => "apwouve",
        "rejected"     => "rejte",
        "cancelled"    => "anile"
      }.each do |status, phrase|
        ev = described_class.from_service_application(service_application(status: status))
        expect(ev.title.downcase).to include(phrase), "wrong title for #{status}"
      end
    end

    it "populates application detail rows with form name + code + paid flag" do
      ev = described_class.from_service_application(service_application)
      rows = ev.details.to_h
      expect(rows["Patnè"]).to eq("DGI")
      expect(rows["Fòm"]).to eq("Deklarasyon Revni")
      expect(rows["Kòd verifikasyon"]).to eq("VER-999")
      expect(rows["Peye"]).to eq("Wi")
      expect(rows["Statè"]).to eq("Submitted")
    end

    it "renders paid=false as 'Non'" do
      ev = described_class.from_service_application(service_application(paid: false))
      expect(ev.details.to_h["Peye"]).to eq("Non")
    end

    it "never returns scan-only or transaction-only fields" do
      ev = described_class.from_service_application(service_application)
      labels = ev.details.map(&:first)
      expect(labels).not_to include("Metòd", "Komin", "Montan", "Referans")
    end
  end

  # ------------------------------------------------------------
  # from_session
  # ------------------------------------------------------------
  describe ".from_session" do
    it "uses the regular login title + icon for familiar devices" do
      ev = described_class.from_session(citizen_session, new_device: false)
      expect(ev.icon).to eq("ri-login-circle-line")
      expect(ev.title).to eq("Ou konekte: Mobile · Pòtoprens")
      expect(ev.status_color).to eq("secondary")
    end

    it "uses an alert title + icon + warning color for a new device" do
      ev = described_class.from_session(citizen_session, new_device: true)
      expect(ev.icon).to eq("ri-alert-line")
      expect(ev.title).to start_with("Nouvo aparèy konekte: ")
      expect(ev.status_color).to eq("warning")
    end

    it "populates session detail rows with device, IP, and location" do
      ev = described_class.from_session(citizen_session, new_device: false)
      rows = ev.details.to_h
      expect(rows["Aparèy"]).to eq("Mobile")
      expect(rows["Adrès IP"]).to eq("190.115.190.1")
      expect(rows["Vil"]).to eq("Pòtoprens")
      expect(rows["Peyi"]).to eq("HT")
      expect(rows["Navigatè"]).to include("iPhone")
    end

    it "has no deep_link (session rows don't link anywhere)" do
      ev = described_class.from_session(citizen_session, new_device: false)
      expect(ev.deep_link).to be_nil
    end

    it "falls back to cs.new_device? when the keyword is not passed" do
      cs = citizen_session
      allow(cs).to receive(:new_device?).and_return(true)
      ev = described_class.from_session(cs) # no keyword
      expect(ev.title).to start_with("Nouvo aparèy konekte: ")
    end
  end

  # ------------------------------------------------------------
  # details: blanks are always dropped regardless of kind
  # ------------------------------------------------------------
  describe "#details blank filtering" do
    it "drops rows whose value is nil or empty string" do
      cg = consent_grant(granted_at: nil, revoked_at: nil, expires_at: nil,
                         last_accessed_at: nil, access_count: 0)
      ev  = described_class.events_from_consent_grant(cg).first
      labels = ev.details.map(&:first)
      expect(labels).not_to include("Bay an dènye", "Revoke an dènye", "Ekspire", "Dènye aksè patnè", "Kantite aksè")
      expect(labels).to include("Patnè", "Statè aktyèl", "Premye konsantman")
    end
  end

  # ------------------------------------------------------------
  # timestamp_label / full_timestamp / date_bucket
  # ------------------------------------------------------------
  describe "time formatting" do
    around do |ex|
      Time.use_zone("UTC") { travel_to(Time.zone.local(2026, 4, 16, 18, 0)) { ex.run } }
    end

    def ev_at(t)
      described_class.new(kind: :session, source_record: OpenStruct.new, timestamp: t,
                           icon: "x", title: "t")
    end

    it "renders today as 'Jodi a a HH:MM'" do
      expect(ev_at(Time.zone.local(2026, 4, 16, 10, 45)).timestamp_label).to eq("Jodi a a 10:45")
    end

    it "renders yesterday as 'Yè a HH:MM'" do
      expect(ev_at(Time.zone.local(2026, 4, 15, 14, 20)).timestamp_label).to eq("Yè a 14:20")
    end

    it "renders 2-6 days ago as 'N jou de sa'" do
      expect(ev_at(3.days.ago).timestamp_label).to eq("3 jou de sa")
    end

    it "renders older same-year events as '15 Me' (day + HT month)" do
      expect(ev_at(Time.zone.local(2026, 5, 15, 12, 0)).timestamp_label).to eq("15 Me")
    end

    it "renders cross-year events with the year included" do
      expect(ev_at(Time.zone.local(2024, 5, 15, 12, 0)).timestamp_label).to eq("15 Me 2024")
    end

    it "full_timestamp is an absolute label with HT month" do
      ev = ev_at(Time.zone.local(2026, 3, 30, 14, 32))
      expect(ev.full_timestamp).to eq("30 Mas 2026 a 14:32")
    end

    it "date_bucket returns :today / :yesterday symbols" do
      expect(ev_at(Time.zone.local(2026, 4, 16, 10, 0)).date_bucket).to eq(:today)
      expect(ev_at(Time.zone.local(2026, 4, 15, 10, 0)).date_bucket).to eq(:yesterday)
      expect(ev_at(Time.zone.local(2026, 3, 1, 10, 0)).date_bucket).to be_a(Date)
    end
  end
end
