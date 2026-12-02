# frozen_string_literal: true

require "rails_helper"

# Billing (credits + billing): one page.
RSpec.describe "Partner Billing (credits)", type: :request do
  let(:partner) do
    create(:partner, sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, credit_balance: 92.15,
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end

  before { sign_in admin, scope: :partner_admin }

  def charge!(amount, at: 1.day.ago)
    partner.credit_ledger_entries.create!(amount: -amount, balance_after: 90, entry_type: "deduction",
                                          endpoint_key: CreditLedgerEntry::PORTAL_LOOKUP_ENDPOINT, created_at: at)
  end

  describe "wallet" do
    it "shows the balance, free trial lookups left and how long the balance lasts" do
      30.times { |i| charge!(0.49, at: (i + 1).days.ago + 1.hour) } # $14.70 over 30 days ≈ $0.49/day

      get partner_portal_credits_path(lang: "en")

      expect(response.body).to include("$92.15", "25 of 25 left", "Lasts about 188 days") # 92.15 / (14.70 / 30)
    end

    it "shows the dashboard lookup price instead of '0 of 25 left' once the trial is used" do
      CreditLedgerEntry::TRIAL_PORTAL_LOOKUPS.times { partner.log_free_portal_lookup!(bonid: "HT-X") }

      get partner_portal_credits_path(lang: "en")

      price = format("$%.2f", PartnerPortal::BonidLookupsController::PORTAL_LOOKUP_COST)
      expect(response.body).to include("Dashboard lookups", "#{price} each", "Your 25 free trial lookups are used.")
      expect(response.body).not_to include("0 of 25 left", "are free, once")
    end

    it "says there is no paid usage instead of dividing by zero" do
      get partner_portal_credits_path(lang: "en")

      expect(response.body).to include("No paid usage in the last 30 days")
      expect(response.body).not_to include("Infinity", "NaN")
    end
  end

  describe "top up" do
    it "accepts custom amounts between $10 and $10,000, like the server" do
      get partner_portal_credits_path(lang: "en")

      expect(response.body).to include('id="customCredits"', 'min="10"', 'max="10000"', 'step="1"')
      expect(response.body).not_to include('min="1000"', "1000000")
    end

    it "shows the HTG rate for MonCash" do
      get partner_portal_credits_path(lang: "en")
      expect(response.body).to include("MonCash will charge", "Rate: 1 USD =")
    end
  end

  describe "prices" do
    it "is one table with the right prices and what the balance covers" do
      get partner_portal_credits_path(lang: "en")

      body = response.body
      expect(body).to include("Free trial", "$0.10 / call", "$0.45 / call", "$0.85 / call", "≈ 921 calls") # 92.15 / 0.10
      # v1 sells three tiers only
      expect(body).to include("Standard", "Verification", "Premium")
      expect(body).not_to include("Health &amp; biometric", "Civil &amp; social", "$0.99", "$1.29", "$0.49 / call", "$1.49", "$1.99")
      expect(body).not_to include("credits/call", "translation missing")
    end
  end

  it "keeps the low-balance email to the same three tiers" do
    expect(partner.credit_purchasing_power.keys).to eq(%i[standard verifications premium])
    expect(partner.credit_purchasing_power).to eq(standard: 921, verifications: 204, premium: 108) # 92.15 / 0.10, 0.45, 0.85
  end

  describe "trial lookups (25, once)" do
    def free_lookup!(at: 1.day.ago)
      partner.credit_ledger_entries.create!(amount: 0, balance_after: 92.15, entry_type: "free_lookup",
                                            endpoint_key: CreditLedgerEntry::PORTAL_LOOKUP_ENDPOINT, created_at: at)
    end

    it "counts every free lookup ever made, not per day" do
      24.times { |i| free_lookup!(at: (i + 2).days.ago) }

      expect(partner.free_portal_lookups_remaining).to eq(1)
      expect(partner.within_free_portal_allowance?).to be(true)

      free_lookup!(at: 1.day.ago)
      expect(partner.free_portal_lookups_remaining).to eq(0)
      expect(partner.within_free_portal_allowance?).to be(false) # and it never resets
    end

    it "charges the Standard price once the trial is used up" do
      25.times { free_lookup! }

      expect { partner.deduct_credits!(amount: PartnerPortal::BonidLookupsController::PORTAL_LOOKUP_COST,
                                       endpoint_key: CreditLedgerEntry::PORTAL_LOOKUP_ENDPOINT) }
        .to change { partner.reload.credit_balance }.by(BigDecimal("-0.10"))
    end
  end

  describe "history" do
    it "shows charges in dollars" do
      charge!(0.49)

      get partner_portal_credits_path(lang: "en")

      expect(response.body).to include("Charge", "−$0.49")
    end

    it "shows the dollars added, not old-unit credits, on older orders" do
      # Before 1 credit = $1, orders stored credits in cents: 10,000 for $100
      partner.partner_payments.create!(payment_method: "moncash", order_id: "ORD-OLD-1", amount: 13833.75, currency: "HTG",
                                       status: "failed", payment_type: "top_up",
                                       metadata: { credits: 10000, usd_amount: 100.0, exchange_rate: "138.3375" })

      get partner_portal_credits_path(tab: "payments", lang: "en")

      # Failed: the amount shows greyed, without "+" (nothing was credited)
      expect(response.body).to include("$100.00", "13,833 HTG")
      expect(response.body).not_to include("$10,000.00", "+$100.00")
    end

    it "shows top-up payments on the Payments tab, filterable" do
      partner.partner_payments.create!(payment_method: "stripe", order_id: "ORD-STRIPE-1", amount: 50, currency: "USD",
                                       status: "completed", payment_type: "top_up", metadata: { credits: 50, usd_amount: 50 })
      partner.partner_payments.create!(payment_method: "moncash", order_id: "ORD-MC-1", amount: 6900, currency: "HTG",
                                       status: "failed", payment_type: "top_up", metadata: { credits: 50 })

      get partner_portal_credits_path(tab: "payments", lang: "en")
      expect(response.body).to include("ORD-STRIPE-1", "ORD-MC-1", "+$50.00", "Completed", "Failed")

      get partner_portal_credits_path(tab: "payments", status: "failed", lang: "en")
      expect(response.body).to include("ORD-MC-1")
      expect(response.body).not_to include("ORD-STRIPE-1")
    end
  end

  describe "old Billing page" do
    it "redirects to the Payments tab, keeping filters (API 402 responses still point here)" do
      get partner_portal_billing_path(status: "failed")

      expect(response).to have_http_status(:moved_permanently)
      expect(response.location).to include("/partner_portal/credits", "tab=payments", "status=failed")
    end

    it "redirects the old history page too" do
      get history_partner_portal_billing_path

      expect(response).to have_http_status(:moved_permanently)
      expect(response.location).to include("tab=payments")
    end
  end
end
