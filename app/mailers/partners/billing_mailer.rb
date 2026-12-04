# frozen_string_literal: true

# app/mailers/partners/billing_mailer.rb
#
# Billing emails for credit-based partner billing.
# Messages in Haitian Creole (primary audience is Haitian businesses).
#
module Partners
  class BillingMailer < ApplicationMailer
    layout "mailer"
    default from: "BonID Billing <billing@verifyem.ht>"

    # ============================================================
    # CREDIT TOP-UP RECEIPT
    # Sent after every successful credit purchase.
    # Shows: credits added, new balance, payment details, rate card.
    # ============================================================
    def credit_receipt(partner, payment, credits, new_balance)
      @partner = partner
      @payment = payment
      @credits = credits
      @new_balance = new_balance
      @usd_amount = credits.to_d.round(2) # 1 credit = $1.00
      @receipt_date = (payment.paid_at if payment.respond_to?(:paid_at)) || Time.current

      # The facture PDF, when one was issued for this payment. None in
      # production until the INVOICE_SELLER_* details are set — the receipt
      # still goes out, just without an attachment.
      @invoice = payment.respond_to?(:invoice) ? payment.reload.invoice : nil
      attachments[@invoice.filename] = InvoicePdf.new(@invoice).render if @invoice

      payer = receipt_payer(partner, payment)
      # A real name only (full_name falls back to the email address)
      payer_name = [ payer&.first_name, payer&.last_name ].compact_blank.join(" ")
      @greeting_name = payer_name.presence || partner.contact_person.presence || partner.name

      # In the language of the admin who paid (else the main admin; else Kreyòl)
      I18n.with_locale(payer&.portal_locale || "ht") do
        @wallet_url = partner_portal_credits_url(lang: I18n.locale)
        @email_product = "bonid"
        @email_badge = I18n.t("mailers.billing_receipt.badge")

        mail(
          to: partner.email,
          subject: receipt_subject(credits)
        )
      end
    end

    # Low balance alert (sent when balance drops below threshold)
    def low_balance_alert(partner)
      @partner = partner
      @balance = partner.credit_balance
      @purchasing_power = partner.credit_purchasing_power
      @wallet_url = partner_portal_credits_url

      # Unified email layout config
      @email_product = "bonid"
      @email_badge = "PARTNER BILLING"
      @email_alert = "Alèt Balans Ba — Aksyon Nesesè"
      @email_alert_type = "danger"

      mail(
        to: partner.email,
        subject: "BonID: Balans ba — #{@balance} Credits rete"
      )
    end

    private

    # "$10.00 added to your balance (FAC-2026-000001)"; French writes 10,00 $.
    # Without an invoice (seller details not set yet) the number is left off.
    def receipt_subject(credits)
      amount = receipt_amount(credits)
      if @invoice
        I18n.t("mailers.billing_receipt.subject", amount: amount, partner: @partner.name, invoice: @invoice.number)
      else
        I18n.t("mailers.billing_receipt.subject_no_invoice", amount: amount, partner: @partner.name)
      end
    end

    # 1,000.00 (en/ht) or 1 000,00 (fr); the $ goes in the translation
    def receipt_amount(value)
      fr = I18n.locale.to_s == "fr"
      ActiveSupport::NumberHelper.number_to_rounded(
        value.to_d, precision: 2, separator: fr ? "," : ".", delimiter: fr ? "\u00A0" : ","
      )
    end
    helper_method :receipt_amount

    # The admin who started the top-up, else the partner's main admin
    def receipt_payer(partner, payment)
      meta = payment.respond_to?(:metadata) && payment.metadata.is_a?(Hash) ? payment.metadata : {}
      payer = partner.users.find_by(id: meta["initiated_by"]) if meta["initiated_by"].present?
      payer || partner.partner_admin_user
    end

    def number_with_delimiter(number)
      number.to_s.reverse.gsub(/(\d{3})(?=\d)/, '\\1,').reverse
    end
  end
end
