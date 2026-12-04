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
    expect(mail.subject).to eq("BonID : $50.00 ajoute pou Zellus (#{invoice.number})")
  end

  it "still sends the receipt, without an attachment, when no invoice was issued" do
    %w[INVOICE_SELLER_NIF INVOICE_TCA].each { |k| ENV.delete(k) }

    mail = receipt
    expect(mail.attachments).to be_empty
    expect(mail.body.encoded).not_to include("PDF atache")
    expect(mail.to).to eq([ partner.email ])
  end

  describe "language" do
    def admin_with(locale)
      create(:user, partner: partner, preferred_locale: locale, first_name: "Ada", last_name: "Lovelace").tap { |u| u.add_role(:partner_admin) }
    end

    {
      "en" => [ "BonID: $50.00 added to Zellus", "Your $50.00 top-up for Zellus is complete.", "Paid via", "Card (Stripe)", "View billing &amp; invoices" ],
      "fr" => [ "BonID : 50,00 $ ajoutés à Zellus", "Votre recharge de 50,00 $ pour Zellus est confirmée.", "Mode de paiement", "Carte (Stripe)", "Voir la facturation" ],
      "ht" => [ "BonID : $50.00 ajoute pou Zellus", "Rechaj $50.00 ou pou Zellus la reyisi.", "Metòd peman", "Kat (Stripe)", "Wè balans ak fakti" ]
    }.each do |locale, (subject, *body)|
      it "follows the paying admin's language (#{locale})" do
        payment.update!(metadata: payment.metadata.merge("initiated_by" => admin_with(locale).id))

        mail = receipt
        html = mail.html_part ? mail.html_part.body.decoded : mail.body.decoded
        expect(mail.subject).to eq(subject)
        expect(html).to include(*body)
        expect(html).to include("lang=#{locale}")
        expect(html).to include("Hello Ada Lovelace,") if locale == "en"
      end
    end

    it "names a USDC payment" do
      payment.update!(metadata: payment.metadata.merge("rail" => "stablecoin", "initiated_by" => admin_with("en").id))

      html = receipt.html_part ? receipt.html_part.body.decoded : receipt.body.decoded
      expect(html).to include("Stablecoin (USDC)")
      expect(html).not_to include("Card (Stripe)")
    end

    it "uses Kreyòl when the partner has no admin" do
      expect(receipt.subject).to eq("BonID : $50.00 ajoute pou Zellus")
    end
  end
end
