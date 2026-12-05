# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Card (Stripe) top-ups", type: :request do
  let(:partner) do
    create(:partner, sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current, credit_balance: 10, stripe_customer_id: "cus_123",
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end

  def paid_session(payment, id: "cs_test_abc")
    Stripe::Checkout::Session.construct_from(
      id: id, object: "checkout.session", payment_status: "paid", currency: "usd", amount_total: 5000,
      client_reference_id: payment.id.to_s, payment_intent: "pi_abc", url: "https://checkout.stripe.com/c/pay/#{id}",
      metadata: { payment_id: payment.id, type: "credit_top_up" }
    )
  end

  describe "starting a top-up" do
    before do
      sign_in admin, scope: :partner_admin
      allow(Stripe::Customer).to receive(:retrieve).and_return(Stripe::Customer.construct_from(id: "cus_123"))
    end

    it "saves a pending order with the session id before sending the partner to Stripe" do
      allow(Stripe::Checkout::Session).to receive(:create) do |args|
        expect(args[:client_reference_id]).to be_present
        expect(args[:success_url]).to end_with("stripe_session={CHECKOUT_SESSION_ID}")
        expect(args[:success_url].count("?")).to eq(1)
        product = args[:line_items].first[:price_data][:product_data]
        order = PartnerPayment.find(args[:client_reference_id]).order_id
        expect(product[:name]).to eq("BonID Credits")
        expect(args.dig(:payment_intent_data, :description)).to eq("BonID credits top-up — #{partner.name} (#{order})")
        expect(product[:description]).to eq("50 credits ($1.00/credit) · #{partner.name} · Ref ##{order.split('-')[1][0, 8]}")
        expect(args[:locale]).to eq("en")
        expect(args.dig(:custom_text, :submit, :message)).to eq("Credits are added to #{partner.name}'s balance automatically once the payment is confirmed.")
        expect(args.dig(:metadata, :order_number)).to eq(order)
        expect(args.dig(:payment_intent_data, :metadata, :order_number)).to eq(order)
        Stripe::Checkout::Session.construct_from(id: "cs_test_abc", url: "https://checkout.stripe.com/c/pay/cs_test_abc")
      end

      expect { post top_up_partner_portal_credits_path, params: { credits: 50, payment_method: "stripe", lang: "en" } }
        .to change { partner.partner_payments.stripe.pending.count }.by(1)

      expect(partner.partner_payments.last).to have_attributes(stripe_session_id: "cs_test_abc", amount: BigDecimal("50"), currency: "USD")
      expect(response).to redirect_to("https://checkout.stripe.com/c/pay/cs_test_abc")
      expect(partner.reload.credit_balance).to eq(BigDecimal("10")) # nothing credited yet
    end

    it "writes the Checkout line item in the partner's language" do
      allow(Stripe::Checkout::Session).to receive(:create) do |args|
        product = args[:line_items].first[:price_data][:product_data]
        expect(product[:name]).to eq("Crédits BonID")
        expect(product[:description]).to start_with("12,50 crédits (1,00 $ US / crédit) · #{partner.name} · Réf. #")
        expect(args[:locale]).to eq("fr")
        Stripe::Checkout::Session.construct_from(id: "cs_test_fr", url: "https://checkout.stripe.com/c/pay/cs_test_fr")
      end

      post top_up_partner_portal_credits_path, params: { credits: "12.5", payment_method: "stripe", lang: "fr" }
    end

    it "makes a new Stripe customer when the saved one isn't in this Stripe account" do
      allow(Stripe::Customer).to receive(:retrieve).with("cus_123")
        .and_raise(Stripe::InvalidRequestError.new("No such customer: 'cus_123'", "id", code: "resource_missing"))
      allow(Stripe::Customer).to receive(:create).and_return(Stripe::Customer.construct_from(id: "cus_new"))
      allow(Stripe::Checkout::Session).to receive(:create) do |args|
        expect(args[:customer]).to eq("cus_new")
        Stripe::Checkout::Session.construct_from(id: "cs_test_new", url: "https://checkout.stripe.com/c/pay/cs_test_new")
      end

      post top_up_partner_portal_credits_path, params: { credits: 50, payment_method: "stripe" }

      expect(partner.reload.stripe_customer_id).to eq("cus_new")
      expect(response).to redirect_to("https://checkout.stripe.com/c/pay/cs_test_new")
    end

    it "keeps stripe_session readable when the page has ?lang=" do
      allow(Stripe::Checkout::Session).to receive(:create) do |args|
        uri = URI(args[:success_url].sub("{CHECKOUT_SESSION_ID}", "cs_x"))
        expect(Rack::Utils.parse_query(uri.query)).to include("lang" => "en", "stripe_session" => "cs_x")
        Stripe::Checkout::Session.construct_from(id: "cs_test_lang", url: "https://checkout.stripe.com/c/pay/cs_test_lang")
      end

      post top_up_partner_portal_credits_path(lang: "en"), params: { credits: 50, payment_method: "stripe" }

      expect(response).to redirect_to("https://checkout.stripe.com/c/pay/cs_test_lang")
    end

    it "marks the order failed if Stripe refuses" do
      allow(Stripe::Checkout::Session).to receive(:create).and_raise(Stripe::InvalidRequestError.new("bad", nil))

      post top_up_partner_portal_credits_path, params: { credits: 50, payment_method: "stripe" }

      expect(partner.partner_payments.last).to be_failed
    end
  end

  describe "webhook" do
    let!(:payment) do
      partner.partner_payments.create!(payment_method: "stripe", amount: 50, currency: "USD", status: "pending",
                                       payment_type: "top_up", stripe_session_id: "cs_test_abc", metadata: { usd_amount: 50 })
    end

    def deliver(type, session)
      event = Stripe::Event.construct_from(id: "evt_1", type: type, data: { object: session.to_hash })
      allow(Stripe::Webhook).to receive(:construct_event).and_return(event)
      post stripe_webhooks_path, params: "{}", headers: { "Stripe-Signature" => "t=1,v1=sig", "Content-Type" => "application/json" }
    end

    it "credits the wallet on checkout.session.completed, once even if Stripe retries" do
      2.times { deliver("checkout.session.completed", paid_session(payment)) }

      expect(response).to have_http_status(:ok)
      expect(partner.reload.credit_balance).to eq(BigDecimal("60"))
      expect(payment.reload).to be_completed
    end

    it "rejects a bad signature" do
      allow(Stripe::Webhook).to receive(:construct_event).and_raise(Stripe::SignatureVerificationError.new("bad sig", "header"))

      post stripe_webhooks_path, params: "{}", headers: { "Stripe-Signature" => "nope" }

      expect(response).to have_http_status(:bad_request)
      expect(partner.reload.credit_balance).to eq(BigDecimal("10"))
    end
  end

  describe "coming back from Stripe" do
    let!(:payment) do
      partner.partner_payments.create!(payment_method: "stripe", amount: 50, currency: "USD", status: "pending",
                                       payment_type: "top_up", stripe_session_id: "cs_test_abc", metadata: { usd_amount: 50 })
    end

    before { sign_in admin, scope: :partner_admin }

    it "credits from Stripe directly if the webhook hasn't arrived, and says so" do
      allow(Stripe::Checkout::Session).to receive(:retrieve).with("cs_test_abc").and_return(paid_session(payment))

      get partner_portal_credits_path(stripe_session: "cs_test_abc", lang: "en")

      expect(response.body).to include("Your credits have been added.", "$60.00")
      expect(payment.reload).to be_completed
    end

    it "says it's confirming while Stripe hasn't confirmed the payment" do
      allow(Stripe::Checkout::Session).to receive(:retrieve)
        .and_return(paid_session(payment).tap { |s| s.payment_status = "unpaid" })

      get partner_portal_credits_path(stripe_session: "cs_test_abc", lang: "en")

      expect(response.body).to include("Confirming your credits")
      expect(partner.reload.credit_balance).to eq(BigDecimal("10"))
    end

    it "shows the card order under Payments" do
      get partner_portal_credits_path(tab: "payments", lang: "en")

      expect(response.body).to include(payment.order_id, "Card", "Pending")
    end
  end
end
