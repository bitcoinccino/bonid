# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Partner Analytics", type: :request do
  def partner_for(sector, dept)
    create(:partner, sector: sector, department_sector: dept, verified_at: Time.current,
                     guidelines_accepted_at: Time.current,
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end

  def sign_in_for(partner)
    admin = create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
    sign_in admin, scope: :partner_admin
  end

  let(:bank) { partner_for("finance", "commercial_bank") }

  describe "tax tabs (the DgiPayment leak)" do
    it "never shows another partner's tax data to a bank" do
      sign_in_for(bank)

      %w[payments fiscal reconciliation].each do |view|
        get partner_portal_analytics_path(view: view)
        expect(response).to redirect_to(partner_portal_analytics_path)
      end

      get partner_portal_analytics_path(lang: "en")
      expect(response.body).not_to include("Peman", "Fiskal", "Rekonsilyasyon")
    end

    it "shows DGI all three tax tabs" do
      sign_in_for(partner_for("government", "dgi"))

      get partner_portal_analytics_path(lang: "en")
      expect(response.body).to include("Peman", "Fiskal", "Rekonsilyasyon")

      get partner_portal_analytics_path(view: "payments")
      expect(response).to have_http_status(:ok)
    end

    it "gives immigration fiscal and reconciliation, but not DGI's payments" do
      sign_in_for(partner_for("government", "immigration"))

      get partner_portal_analytics_path(view: "fiscal")
      expect(response).to have_http_status(:ok)
      get partner_portal_analytics_path(view: "payments")
      expect(response).to redirect_to(partner_portal_analytics_path)
    end
  end

  describe "tax tab geography (small counts)" do
    def suppress(counts) = PartnerPortal::AnalyticsController.new.send(:suppress_small, counts)

    it "leaves areas with 1–4 receipts off the chart and counts them" do
      shown, hidden = suppress("Ouest" => 40, "Sud" => 9, "Nippes" => 3, "Nord" => 1, "Centre" => 2)
      expect(shown).to eq("Ouest" => 40, "Sud" => 9)
      expect(hidden).to eq(3)
    end

    it "hides the smallest shown area too when only one would be hidden, so it can't be subtracted out" do
      shown, hidden = suppress("Ouest" => 40, "Sud" => 9, "Nippes" => 3)
      expect(shown).to eq("Ouest" => 40)
      expect(hidden).to eq(2)
    end

    it "keeps everything when no area is small" do
      expect(suppress("Ouest" => 40, "Sud" => 9)).to eq([ { "Ouest" => 40, "Sud" => 9 }, 0 ])
    end

    it "explains the hidden areas in every language" do
      %i[en fr ht].each do |locale|
        I18n.with_locale(locale) do
          expect(I18n.t("partner_portal.analytics.small_communes_hidden", count: 3)).to start_with("3 ")
          expect(I18n.t("partner_portal.analytics.small_departments_hidden", count: 1)).not_to include("translation missing")
        end
      end
    end
  end

  describe "verification analytics (every sector)" do
    let(:submission) do
      create(:identity_submission, :approved).tap { |s| s.update_columns(bonid: "DL-1988-M-OU-P8697XDS") }
    end

    before do
      sign_in_for(bank)
      QrScan.create!(identity_submission: submission, partner: bank, scanned_at: 2.days.ago, verified_by: "Partner",
                     metadata: { staff_name: "Marie Teller", credits: 0 })
      QrScan.create!(identity_submission: submission, partner: bank, scanned_at: 1.day.ago, manual: true, verified_by: "Partner",
                     metadata: { suffix_lookup: true, staff_name: "Marie Teller", credits: 0.49 })
      PartnerAuditLog.create!(partner: bank, event: "identity_mismatch", created_at: 1.day.ago,
                              metadata: { bonid: submission.bonid, staff_name: "Jean Clerk" })
      PartnerApiLog.create!(partner: bank, endpoint: "/api/v1/identity/#{submission.bonid}", request_method: "GET",
                            status_code: 200, status: 0, requested_at: 3.hours.ago, response_time_ms: 40, bonid: submission.bonid)
      PartnerApiLog.create!(partner: bank, endpoint: "/api/v1/consents", request_method: "POST",
                            status_code: 422, status: 1, requested_at: 2.hours.ago, response_time_ms: 20)
      bank.credit_ledger_entries.create!(amount: -0.49, balance_after: 10, entry_type: "deduction",
                                         endpoint_key: CreditLedgerEntry::PORTAL_LOOKUP_ENDPOINT, created_at: 1.day.ago)
      bank.credit_ledger_entries.create!(amount: 0, balance_after: 10, entry_type: "free_lookup",
                                         endpoint_key: CreditLedgerEntry::PORTAL_LOOKUP_ENDPOINT, created_at: 2.days.ago)
    end

    it "computes the KPIs from the full data" do
      o = VerificationAnalytics.new(bank, days: 30)

      expect(o.outcomes).to eq("verified" => 2, "confirmed" => 1, "mismatch" => 1, "failed" => 0)
      expect(o.mismatch_rate).to eq(50.0)                        # 1 mismatch / (1 confirmed + 1 mismatch)
      expect(o.daily_by_method.transform_values { |h| h.values.sum }).to eq("qr" => 1, "typed" => 2, "api" => 1)
      expect(o.credits).to include(portal_spent: BigDecimal("0.49"), paid_lookups: 1, free_lookups: 1)
      expect(o.api).to include(total: 2, errors: 1, error_rate: 50.0, avg_ms: 30)  # every request, not a sample
      expect(o.staff_leaderboard.first).to include("staff_name" => "Marie Teller", "checks" => 2)
    end

    it "renders the dashboard with a screen-reader summary of the chart" do
      get partner_portal_analytics_path(lang: "en")

      expect(response.body).to include("Identity checks", "Mismatch rate", "Checks per day", "Marie Teller", "Jean Clerk",
                                       "4 checks in the last 30 days: 1 scanned, 2 manual, 1 API.")
      expect(response.body).not_to include("Show as a table")
      expect(response.body).not_to include("Analitik API")
    end

    it "switches period" do
      get partner_portal_analytics_path(days: 7, lang: "en")
      expect(response.body).to match(/va-period is-active[^>]*>Last 7 days/)
    end
  end
end
