# frozen_string_literal: true

require "rails_helper"

RSpec.describe Invoice do
  let(:partner) { create(:partner, name: "Zellus", street_address: "12 Rue Capois", commune: "Port-au-Prince", country: "Haiti") }

  around do |ex|
    keys = %w[INVOICE_SELLER_NAME INVOICE_SELLER_NIF INVOICE_SELLER_STREET INVOICE_SELLER_COMMUNAL_SECTION
              INVOICE_SELLER_POSTAL_CODE INVOICE_SELLER_COMMUNE INVOICE_SELLER_DEPARTMENT INVOICE_TCA INVOICE_SIGNATORY]
    saved = keys.to_h { |k| [ k, ENV[k] ] }
    ex.run
  ensure
    saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end

  def configure!(tca: "exempt")
    ENV["INVOICE_SELLER_NAME"] = "Seller Test SA"
    ENV["INVOICE_SELLER_NIF"] = "111-222-333-4"
    ENV["INVOICE_SELLER_STREET"] = "1 Rue Test"
    ENV["INVOICE_SELLER_COMMUNAL_SECTION"] = "3e Section Bellevue"
    ENV["INVOICE_SELLER_POSTAL_CODE"] = "ht6140"
    ENV["INVOICE_SELLER_COMMUNE"] = "Pétion-Ville"
    ENV["INVOICE_SELLER_DEPARTMENT"] = "Ouest"
    ENV["INVOICE_TCA"] = tca
  end

  def paid!(amount: 50, currency: "USD", method: "stripe", meta: { usd_amount: 50 })
    partner.partner_payments.create!(payment_method: method, amount: amount, currency: currency, status: "completed",
                                     payment_type: "top_up", paid_at: Time.current, credits: meta[:usd_amount], metadata: meta)
  end

  it "issues nothing until the seller details are configured" do
    %w[INVOICE_SELLER_NAME INVOICE_SELLER_NIF INVOICE_SELLER_STREET INVOICE_SELLER_COMMUNE INVOICE_SELLER_DEPARTMENT INVOICE_TCA].each { |k| ENV.delete(k) }

    expect(described_class.issue_for!(paid!)).to be_nil
    expect(Invoicing.missing).to eq(%w[INVOICE_SELLER_NIF INVOICE_TCA]) # name + address have defaults
    expect(Invoicing.seller["name"]).to eq("Verifyem")
  end

  it "numbers invoices in one unbroken series, once per payment" do
    configure!
    first = described_class.issue_for!(paid!)
    again = described_class.issue_for!(first.partner_payment)
    second = described_class.issue_for!(paid!)

    expect(again).to eq(first)
    expect([ first.sequence, second.sequence ]).to eq([ 1, 2 ])
    expect(second.number).to eq("FAC-#{Time.current.year}-000002")
  end

  it "prints the exemption notice and no tax when exempt" do
    configure!(tca: "exempt")
    invoice = described_class.issue_for!(paid!)

    expect(invoice).to have_attributes(subtotal: 50, tca_amount: 0, total: 50, tca_notice: "TCA non applicable - article 193 du CGI")
  end

  it "takes 10% TCA out of the price paid when TCA applies" do
    configure!(tca: "10")
    invoice = described_class.issue_for!(paid!(amount: 55, meta: { usd_amount: 55 }))

    expect(invoice).to have_attributes(subtotal: BigDecimal("50"), tca_amount: BigDecimal("5"), total: BigDecimal("55"), tca_notice: nil)
  end

  it "invoices MonCash top-ups in HTG at the order's own exchange rate" do
    configure!
    invoice = described_class.issue_for!(paid!(amount: 13833.75, currency: "HTG", method: "moncash",
                                               meta: { credits: 10000, usd_amount: 100.0, exchange_rate: "138.3375" }))

    # 100 credits x 138.3375 = 13,833.75 HTG: no drift from back-computing the rounded total
    expect(invoice).to have_attributes(currency: "HTG", credits: BigDecimal("100"), total: BigDecimal("13833.75"),
                                       unit_price: BigDecimal("138.3375"), exchange_rate: BigDecimal("138.3375"),
                                       htg_equivalent: nil)
  end

  it "takes TCA out of the MonCash unit price when it applies" do
    configure!(tca: "10")
    invoice = described_class.issue_for!(paid!(amount: 13833.75, currency: "HTG", method: "moncash",
                                               meta: { usd_amount: 100.0, exchange_rate: "138.3375" }))

    expect(invoice.unit_price).to eq(BigDecimal("125.7614")) # 138.3375 / 1.10
  end

  it "shows the HTG equivalent of a card invoice at the rate of the payment date, frozen" do
    configure!
    invoice = described_class.issue_for!(paid!(amount: 50, meta: { usd_amount: 50, exchange_rate: "138.3375" }))
    CurrencyRate.create!(rate: 150, effective_rate: 150) # rates change later...

    expect(invoice.reload).to have_attributes(currency: "USD", exchange_rate: BigDecimal("138.3375"),
                                              htg_equivalent: BigDecimal("6916.88")) # ...the invoice doesn't
  end

  it "writes both addresses in the standard Haitian format" do
    configure!
    section = create(:communal_section, name: "6e Section La Fosse", postal_code: "HT6180")
    section.commune.update!(name: "Tabarre")
    Address.create!(addressable: partner, street_address: "Rue Rebbeca #12", communal_section: section, postal_code: "HT6180", country: "Haiti")

    invoice = described_class.issue_for!(paid!)

    expect(invoice.buyer["address_lines"]).to eq([ "Rue Rebbeca #12", "6e Section La Fosse", "HT6180 TABARRE, OUEST", "HAITI" ])
    expect(invoice.seller["address_lines"]).to eq([ "1 Rue Test", "3e Section Bellevue", "HT6140 PÉTION-VILLE, OUEST", "HAITI" ])
  end

  it "uses BonID's address by default, and the INVOICE_SELLER_* values when set" do
    configure!
    %w[INVOICE_SELLER_STREET INVOICE_SELLER_COMMUNAL_SECTION INVOICE_SELLER_POSTAL_CODE
       INVOICE_SELLER_COMMUNE INVOICE_SELLER_DEPARTMENT].each { |k| ENV.delete(k) }

    expect(Invoicing.seller_address_lines).to eq([ "21 Gerard Martelly Blvd", "4e Section Cotes de Fer", "HT0220 CÔTES DE FER, SUD-EST", "HAITI" ])
    expect(Invoicing.ready?).to be(true)

    ENV["INVOICE_SELLER_COMMUNE"] = "Jacmel"
    expect(Invoicing.seller_address_lines).to include("HT0220 JACMEL, SUD-EST")
  end

  it "freezes the buyer and seller at issue" do
    configure!
    partner.update!(billing_legal_name: "Zellus SA", nif: "1234567890")
    invoice = described_class.issue_for!(paid!)
    partner.update!(billing_legal_name: "Renamed")

    expect(invoice.reload.buyer).to include("name" => "Zellus SA", "nif" => "123-456-789-0")
    expect(invoice.seller).to include("name" => "Seller Test SA", "nif" => "111-222-333-4")
  end

  it "renders a PDF with the legal fields" do
    configure!
    partner.update!(nif: "123-456-789-0")
    invoice = described_class.issue_for!(paid!(amount: 50, meta: { usd_amount: 50, exchange_rate: "138.3375" }))

    # Capture every string Prawn is asked to draw (PDF text is glyph-encoded)
    drawn = []
    allow_any_instance_of(InvoicePdf).to receive(:text).and_wrap_original { |m, str, *a, **k| drawn << str; m.call(str, *a, **k) }
    allow_any_instance_of(InvoicePdf).to receive(:text_box).and_wrap_original { |m, str, *a, **k| drawn << str; m.call(str, *a, **k) }
    allow(Prawn::Text::Box).to receive(:new).and_wrap_original { |m, str, *a, **k| drawn << str; m.call(str, *a, **k) }
    pdf = InvoicePdf.new(invoice).render
    printed = drawn.join("\n")

    expect(pdf).to start_with("%PDF")
    expect(printed).to include("FACTURE", invoice.number, "Seller Test SA", "NIF : 111-222-333-4", "NIF : 123-456-789-0",
                               "HT6140 PÉTION-VILLE, OUEST", "Adresse non communiquée",
                               "Équivalent : 6 916,88 HTG (taux : 1 USD = 138,3375 HTG)",
                               "TCA non applicable - article 193 du CGI", "Total TTC", "Crédits BonID prépayés")
  end

  it "prints the exchange rate on a MonCash invoice" do
    configure!
    invoice = described_class.issue_for!(paid!(amount: 13833.75, currency: "HTG", method: "moncash",
                                               meta: { usd_amount: 100.0, exchange_rate: "138.3375" }))
    drawn = []
    allow_any_instance_of(InvoicePdf).to receive(:text).and_wrap_original { |m, str, *a, **k| drawn << str; m.call(str, *a, **k) }
    InvoicePdf.new(invoice).render

    expect(drawn).to include("Taux de change : 1 USD = 138,3375 HTG")
  end

  it "validates and formats the partner NIF" do
    partner.update!(nif: "1234567890")
    expect(partner.reload.nif).to eq("123-456-789-0")
    expect(partner.update(nif: "12345")).to be(false)
  end
end
