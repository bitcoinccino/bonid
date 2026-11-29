# frozen_string_literal: true

require "rails_helper"
require "csv"

# Verifications: one history of every identity check, Portal and API.
RSpec.describe "Partner verification history", type: :request do
  let(:partner) do
    create(:partner, sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current,
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end
  let(:submission) do
    create(:identity_submission, :approved).tap do |s|
      s.update_columns(bonid: "DL-1988-M-OU-P8697XDS")
      s.user.update_columns(first_name: "Davidson", last_name: "Louis", bonid: "DL-1988-M-OU-P8697XDS")
    end
  end

  before { sign_in admin, scope: :partner_admin }

  def scan!(at:, typed: false, staff: "Marie Teller", credits: 0.49)
    QrScan.create!(identity_submission: submission, partner: partner, scanned_at: at, manual: typed,
                   verified_by: "Partner", ip_address: "1.1.1.1",
                   metadata: { suffix_lookup: typed, staff_name: staff, credits: credits }.compact)
  end

  def mismatch!(at:)
    PartnerAuditLog.create!(partner: partner, event: "identity_mismatch", created_at: at,
                            metadata: { bonid: submission.bonid, citizen_name: "Davidson Louis", staff_name: "Marie Teller" })
  end

  def api_call!(at:, status: 200, bonid: submission.bonid, credits: 0.49)
    PartnerApiLog.create!(partner: partner, endpoint: "/api/v1/identity/#{bonid}", request_method: "GET",
                          status_code: status, status: (status < 300 ? 0 : 1), requested_at: at,
                          bonid: bonid, credits_charged: (status < 300 ? credits : 0))
  end

  it "lists Portal and API checks together, newest first, with staff and cost" do
    scan!(at: 3.hours.ago)                        # QR scan
    scan!(at: 2.hours.ago, typed: true)           # typed + Confirm
    mismatch!(at: 90.minutes.ago)                 # Not a Match
    api_call!(at: 1.hour.ago)                     # API verified

    get partner_portal_verifications_path(lang: "en")

    body = response.body
    expect(response).to have_http_status(:ok)
    expect(body).to include("Davidson Louis", "Marie Teller", "Automated", "$0.49", "4 checks")
    expect(body).to include("Portal · QR scan", "Portal · 6 characters", "API")
    expect(body).to include("Verified", "Confirmed", "Not a match")
    expect(body).not_to include("DL-1988-M-OU-P8697XDS") # BonID is masked
    keys = body.scan(/data-row="([a-z]+)-\d+"/).flatten
    expect(keys).to eq(%w[api mismatch scan scan])
  end

  it "filters by channel" do
    scan!(at: 2.hours.ago)
    api_call!(at: 1.hour.ago)

    get partner_portal_verifications_path(channel: "api", lang: "en")
    expect(response.body.scan(/data-row="([a-z]+)-/).flatten).to eq(%w[api])

    get partner_portal_verifications_path(channel: "portal", lang: "en")
    expect(response.body.scan(/data-row="([a-z]+)-/).flatten).to eq(%w[scan])
  end

  it "filters by result" do
    scan!(at: 3.hours.ago)
    mismatch!(at: 2.hours.ago)
    api_call!(at: 1.hour.ago, status: 404, bonid: "XX-1990-M-OU-P0000ZZZ")

    get partner_portal_verifications_path(outcome: "failure", lang: "en")

    expect(response.body.scan(/data-row="([a-z]+)-/).flatten).to eq(%w[api mismatch])
    expect(response.body).to include("Not found", "Failed")
  end

  it "filters by date range" do
    scan!(at: 10.days.ago)
    scan!(at: 1.day.ago)

    get partner_portal_verifications_path(from: 3.days.ago.to_date.iso8601, lang: "en")

    expect(response.body).to include("1 checks")
  end

  it "never shows another partner's checks" do
    other = create(:partner)
    QrScan.create!(identity_submission: submission, partner: other, scanned_at: 1.hour.ago, verified_by: "Partner")

    get partner_portal_verifications_path(lang: "en")

    expect(response.body).to include("No identity checks yet")
  end

  it "paginates in the database" do
    (VerificationHistory::PER_PAGE + 2).times { |i| scan!(at: (i + 1).minutes.ago) }

    get partner_portal_verifications_path(lang: "en")
    expect(response.body.scan(/data-row="/).size).to eq(VerificationHistory::PER_PAGE)
    expect(response.body).to include("Page 1 of 2", "Next")

    get partner_portal_verifications_path(page: 2, lang: "en")
    expect(response.body.scan(/data-row="/).size).to eq(2)
  end

  it "names the officer on police scans, old and new" do
    officer = create(:officer, partner: partner)
    allow(officer).to receive(:full_name).and_return("Inspecteur Paul")

    # Older officer scan: the name is only in verified_by
    QrScan.create!(identity_submission: submission, partner: partner, officer: officer,
                   scanned_at: 2.hours.ago, verified_by: "Inspecteur Paul")
    # New officer scan through QrScanLogger: name saved as staff
    request_double = instance_double(ActionDispatch::Request, remote_ip: "127.0.0.1", user_agent: "rspec", headers: {})
    allow(QrScanLogger).to receive(:lookup_geo).and_return({})
    QrScanLogger.log!(submission: submission, request: request_double, source: "officer_scan", officer: officer, partner: partner)
    expect(QrScan.order(:id).last.metadata).to include("staff_name" => "Inspecteur Paul")

    get partner_portal_verifications_path(lang: "en")

    expect(response.body.scan("Inspecteur Paul").size).to eq(2)
  end

  it "reads the cost of older scans from the credit ledger" do
    at = 2.hours.ago
    QrScan.create!(identity_submission: submission, partner: partner, scanned_at: at, manual: true,
                   verified_by: "Partner", metadata: { suffix_lookup: true }) # no cost saved
    partner.credit_ledger_entries.create!(amount: -0.49, balance_after: 10, entry_type: "deduction",
                                          endpoint_key: CreditLedgerEntry::PORTAL_LOOKUP_ENDPOINT,
                                          bonid: submission.bonid, created_at: at + 1.second)

    get partner_portal_verifications_path(lang: "en")

    expect(response.body).to include("$0.49")
  end

  it "shows older free lookups as Free, and leaves unknown costs as —" do
    QrScan.create!(identity_submission: submission, partner: partner, scanned_at: 3.hours.ago,
                   verified_by: "Partner", metadata: {})
    partner.credit_ledger_entries.create!(amount: 0, balance_after: 0, entry_type: "free_lookup",
                                          endpoint_key: CreditLedgerEntry::PORTAL_LOOKUP_ENDPOINT,
                                          bonid: submission.bonid, created_at: 3.hours.ago)
    QrScan.create!(identity_submission: submission, partner: partner, scanned_at: 1.day.ago,
                   verified_by: "Partner", metadata: {}) # no ledger entry near it

    get partner_portal_verifications_path(lang: "en")

    cells = response.body.scan(%r{<td class="vh-num vh-nowrap">\s*(.*?)\s*</td>}m).flatten
    expect(cells).to eq([ "Free", "—" ])
  end

  it "shows failed API calls as Free (never charged)" do
    api_call!(at: 1.hour.ago, status: 404).update_columns(credits_charged: nil)

    get partner_portal_verifications_path(lang: "en")

    expect(response.body).to match(%r{<td class="vh-num vh-nowrap">\s*Free\s*</td>}m)
  end

  describe "CSV export" do
    def csv_rows
      get partner_portal_verifications_path(format: :csv, **@filters.to_h, lang: "en")
      CSV.parse(response.body, headers: true)
    end

    before { @filters = {} }

    it "downloads every matching row, not just one page, with the page's columns" do
      (VerificationHistory::PER_PAGE + 5).times { |i| scan!(at: (i + 1).minutes.ago) }
      api_call!(at: 10.seconds.ago)

      rows = csv_rows

      expect(response.media_type).to eq("text/csv")
      expect(response.headers["Content-Disposition"]).to include("attachment", "bonid-verifications-")
      expect(rows.size).to eq(VerificationHistory::PER_PAGE + 6)
      expect(rows.headers).to eq([ "Date & time", "Citizen", "BonID", "Channel", "Result", "Staff", "Cost (USD)" ])
      expect(rows.first.to_h).to include("Channel" => "API", "Result" => "Verified", "Staff" => "Automated", "Cost (USD)" => "0.49")
      expect(rows.first["BonID"]).to eq("DL-****-*-**-697XDS") # masked as on screen
    end

    it "uses the current filters" do
      scan!(at: 2.hours.ago)
      api_call!(at: 1.hour.ago)
      @filters = { channel: "portal" }

      expect(csv_rows.map { |r| r["Channel"] }).to eq([ "Portal · QR scan" ])
    end

    it "neutralises spreadsheet formulas in names" do
      scan!(at: 1.hour.ago, staff: "=HYPERLINK(\"http://evil\")")

      expect(csv_rows.first["Staff"]).to start_with("'=")
    end

    it "is written to the partner audit log" do
      scan!(at: 1.hour.ago)

      expect { csv_rows }.to change { PartnerAuditLog.where(event: "verifications_exported").count }.by(1)
      expect(PartnerAuditLog.last.metadata).to include("rows" => 1, "staff_id" => admin.id)
    end

    it "shows an Export button carrying the filters" do
      scan!(at: 1.hour.ago)

      get partner_portal_verifications_path(channel: "portal", lang: "en")

      expect(response.body).to match(%r{/partner_portal/verifications\.csv\?channel=portal})
      expect(response.body).to include("Export CSV")
    end
  end

  it "links from the API page to the API history" do
    get partner_portal_api_keys_path(lang: "en")

    expect(response.body).to match(%r{/partner_portal/verifications\?channel=api})
  end
end
