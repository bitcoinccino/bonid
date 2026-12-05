# frozen_string_literal: true

require "rails_helper"

# USDC top-ups go through the same Stripe Checkout and webhook as cards,
# behind STRIPE_STABLECOIN_ENABLED (off by default).
RSpec.describe "Stablecoin (USDC) top-ups", type: :request do
  around do |ex|
    original = ENV["STRIPE_STABLECOIN_ENABLED"]
    ex.run
  ensure
    original.nil? ? ENV.delete("STRIPE_STABLECOIN_ENABLED") : ENV["STRIPE_STABLECOIN_ENABLED"] = original
  end

  let(:partner) do
    create(:partner, sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, credit_balance: 10, stripe_customer_id: "cus_123",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end

  before do
    sign_in admin, scope: :partner_admin
    allow(Stripe::Customer).to receive(:retrieve).and_return(Stripe::Customer.construct_from(id: "cus_123"))
  end

  context "when off (default)" do
    before { ENV.delete("STRIPE_STABLECOIN_ENABLED") }

    it "doesn't offer it and refuses a forged request" do
      get partner_portal_credits_path(lang: "en")
      expect(response.body).not_to include('value="stablecoin"')

      expect(Stripe::Checkout::Session).not_to receive(:create)
      expect { post top_up_partner_portal_credits_path, params: { credits: 50, payment_method: "stablecoin" } }
        .not_to change(PartnerPayment, :count)
      expect(response).to redirect_to(partner_portal_credits_path)
    end
  end

  context "when on" do
    before { ENV["STRIPE_STABLECOIN_ENABLED"] = "true" }

    it "offers it next to Card and MonCash" do
      get partner_portal_credits_path(lang: "en")
      expect(response.body).to include('value="stablecoin"', "Stablecoin (USDC)")
    end

    it "opens Checkout with USDC as the only method and labels the order" do
      allow(Stripe::Checkout::Session).to receive(:create) do |args|
        expect(args[:payment_method_types]).to eq([ "crypto" ])
        expect(args[:line_items].first[:price_data][:currency]).to eq("usd")
        Stripe::Checkout::Session.construct_from(id: "cs_test_usdc", url: "https://checkout.stripe.com/c/pay/cs_test_usdc")
      end

      post top_up_partner_portal_credits_path, params: { credits: 100, payment_method: "stablecoin" }

      payment = partner.partner_payments.last
      expect(payment).to have_attributes(payment_method: "stripe", method_key: "stablecoin", amount: BigDecimal("100"))
      expect(response).to redirect_to("https://checkout.stripe.com/c/pay/cs_test_usdc")
      expect(partner.reload.credit_balance).to eq(BigDecimal("10")) # nothing until Stripe says paid
    end

    it "credits only once Stripe reports it paid, as USDC" do
      payment = partner.partner_payments.create!(payment_method: "stripe", amount: 100, currency: "USD", status: "pending",
                                                 payment_type: "top_up", stripe_session_id: "cs_test_usdc",
                                                 metadata: { usd_amount: 100, rail: "stablecoin" })
      session = ->(status) {
        Stripe::Checkout::Session.construct_from(id: "cs_test_usdc", payment_status: status, currency: "usd",
                                                 amount_total: 10_000, client_reference_id: payment.id.to_s,
                                                 payment_intent: "pi_usdc", metadata: {})
      }

      expect(StripeTopUpFulfillment.call(session.("unpaid")).status).to eq(:not_paid)
      expect(partner.reload.credit_balance).to eq(BigDecimal("10"))

      expect(StripeTopUpFulfillment.call(session.("paid")).status).to eq(:fulfilled)
      expect(partner.reload.credit_balance).to eq(BigDecimal("110"))
      expect(partner.credit_ledger_entries.order(:created_at).last.description).to include("(USDC)")
    end
  end
end
