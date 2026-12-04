# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Partner invoices", type: :request do
  let(:partner) do
    create(:partner, sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current,
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end

  around do |ex|
    env = { "INVOICE_SELLER_NAME" => "Seller Test SA", "INVOICE_SELLER_NIF" => "111-222-333-4",
            "INVOICE_SELLER_STREET" => "1 Rue Test", "INVOICE_SELLER_COMMUNE" => "Pétion-Ville",
            "INVOICE_SELLER_DEPARTMENT" => "Ouest", "INVOICE_TCA" => "exempt" }
    saved = env.keys.to_h { |k| [ k, ENV[k] ] }
    ENV.update(env)
    ex.run
  ensure
    saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end

  before { sign_in admin, scope: :partner_admin }

  def invoice_for(owner)
    payment = owner.partner_payments.create!(payment_method: "stripe", amount: 50, currency: "USD", status: "completed",
                                             payment_type: "top_up", paid_at: Time.current, metadata: { usd_amount: 50 })
    Invoice.issue_for!(payment)
  end

  it "downloads the partner's own invoice as a PDF" do
    invoice = invoice_for(partner)

    get partner_portal_invoice_path(invoice, format: :pdf)

    expect(response.media_type).to eq("application/pdf")
    expect(response.headers["Content-Disposition"]).to include("inline", invoice.filename) # opens in the browser

    get partner_portal_invoice_path(invoice, format: :pdf, download: 1)
    expect(response.headers["Content-Disposition"]).to include("attachment", invoice.filename)
  end

  it "never serves another partner's invoice" do
    other = invoice_for(create(:partner))

    get partner_portal_invoice_path(other, format: :pdf)

    expect(response).to redirect_to(partner_portal_credits_path(tab: "payments"))
  end

  it "links each invoice from the Payments tab" do
    invoice = invoice_for(partner)

    get partner_portal_credits_path(tab: "payments", lang: "en")

    expect(response.body).to include(invoice.number, partner_portal_invoice_path(invoice, format: :pdf))
  end

  it "lets the partner save billing details with a valid NIF" do
    patch partner_portal_setting_path(partner), params: { partner: { billing_legal_name: "Banque SA", nif: "1234567890" } }

    expect(partner.reload).to have_attributes(billing_legal_name: "Banque SA", nif: "123-456-789-0")
  end

  it "issues the invoice when a card top-up is credited" do
    payment = partner.partner_payments.create!(payment_method: "stripe", amount: 50, currency: "USD", status: "pending",
                                               payment_type: "top_up", stripe_session_id: "cs_inv_1", metadata: { usd_amount: 50 })
    session = Stripe::Checkout::Session.construct_from(id: "cs_inv_1", payment_status: "paid", currency: "usd", amount_total: 5000,
                                                       client_reference_id: payment.id.to_s, payment_intent: "pi_inv")

    StripeTopUpFulfillment.call(session)

    expect(payment.reload.invoice).to be_present
  end
end
