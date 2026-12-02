# frozen_string_literal: true

require "rails_helper"

# The top-up receipt carries the facture PDF when one was issued, and still
# goes out without it while the seller details aren't configured.
RSpec.describe Partners::BillingMailer, "credit_receipt" do
  let(:partner) { create(:partner, name: "Zellus", street_address: "12 Rue Capois", commune: "Port-au-Prince", country: "Haiti") }
  let(:payment) do
    partner.partner_payments.create!(payment_method: "stripe", amount: 50, currency: "USD", status: "completed",
                                     payment_type: "top_up", paid_at: Time.current, credits: 50, metadata: { usd_amount: 50 })
  end

  around do |ex|
    keys = %w[INVOICE_SELLER_NAME INVOICE_SELLER_NIF INVOICE_SELLER_STREET INVOICE_SELLER_COMMUNAL_SECTION
              INVOICE_SELLER_POSTAL_CODE INVOICE_SELLER_COMMUNE INVOICE_SELLER_DEPARTMENT INVOICE_TCA INVOICE_SIGNATORY]
    saved = keys.to_h { |k| [ k, ENV[k] ] }
    ex.run
  ensure
    saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end

  def receipt = described_class.credit_receipt(partner, payment, 50, 50)

  it "attaches the invoice PDF and names it in the email" do
    ENV["INVOICE_SELLER_NAME"] = "Seller Test SA"
    ENV["INVOICE_SELLER_NIF"] = "111-222-333-4"
    ENV["INVOICE_SELLER_STREET"] = "1 Rue Test"
    ENV["INVOICE_SELLER_COMMUNE"] = "Pétion-Ville"
    ENV["INVOICE_SELLER_DEPARTMENT"] = "Ouest"
    ENV["INVOICE_TCA"] = "exempt"
    invoice = Invoice.issue_for!(payment)
    expect(invoice).to be_present

    mail = receipt
    expect(mail.attachments.map(&:filename)).to eq([ "#{invoice.number}.pdf" ])
    expect(mail.attachments.first.content_type).to start_with("application/pdf")
    expect(mail.attachments.first.body.decoded).to start_with("%PDF")
    expect(mail.html_part.body.decoded).to include(invoice.number, "PDF atache")
  end

  it "still sends the receipt, without an attachment, when no invoice was issued" do
    %w[INVOICE_SELLER_NIF INVOICE_TCA].each { |k| ENV.delete(k) }

    mail = receipt
    expect(mail.attachments).to be_empty
    expect(mail.body.encoded).not_to include("PDF atache")
    expect(mail.to).to eq([ partner.email ])
  end
end
