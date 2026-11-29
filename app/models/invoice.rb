# frozen_string_literal: true

# A facture for one completed top-up (PartnerPayment). Issued once, numbered
# in a single unbroken series, with seller / buyer / amounts frozen at issue.
#
# Amounts: the partner paid `total` (what MonCash / Stripe charged). If TCA
# applies (INVOICE_TCA = rate), that price INCLUDES it: subtotal (hors TCA) =
# total / (1 + rate), TCA = total - subtotal. If exempt, subtotal = total and
# the exemption notice is printed. Nothing is issued until Invoicing.ready?.
class Invoice < ApplicationRecord
  SEQUENCE_LOCK = 4_242_001 # pg advisory lock key for numbering

  belongs_to :partner
  belongs_to :partner_payment

  validates :sequence, :number, presence: true, uniqueness: true
  validates :issued_at, :currency, :credits, :unit_price, :subtotal, :total, presence: true

  scope :recent, -> { order(sequence: :desc) }

  # Issue the invoice for a completed payment (idempotent). Returns the
  # invoice, or nil when it can't be issued yet (not completed, or the seller
  # details aren't configured).
  def self.issue_for!(payment)
    return payment.invoice if payment.invoice
    return nil unless payment.completed? && Invoicing.ready?

    transaction do
      connection.execute("SELECT pg_advisory_xact_lock(#{SEQUENCE_LOCK})")
      return payment.reload.invoice if payment.reload.invoice

      sequence = (maximum(:sequence) || 0) + 1
      issued_at = Time.current
      total = BigDecimal(payment.amount.to_s).round(2)
      credits = invoice_credits(payment)
      rate = Invoicing.tca_rate
      subtotal = rate.zero? ? total : (total / (1 + rate / 100)).round(2)
      fx = exchange_rate_for(payment)
      # HTG invoices: unit price from the order's own rate (not back-computed
      # from the rounded total); USD: price per credit
      unit_price = if payment.currency == "HTG" && fx
        (fx / (1 + rate / 100)).round(4)
      elsif credits.positive?
        (subtotal / credits).round(4)
      else
        subtotal
      end

      create!(
        partner: payment.partner, partner_payment: payment,
        sequence: sequence,
        number: format("%s-%d-%06d", Invoicing.number_prefix, issued_at.year, sequence),
        issued_at: issued_at,
        currency: payment.currency,
        credits: credits,
        unit_price: unit_price,
        subtotal: subtotal,
        tca_rate: rate,
        tca_amount: total - subtotal,
        total: total,
        exchange_rate: fx,
        htg_equivalent: (payment.currency == "USD" && fx ? (total * fx).round(2) : nil),
        tca_notice: (Invoicing.exempt_notice if rate.zero?),
        seller: Invoicing.seller,
        buyer: buyer_snapshot(payment.partner)
      )
    end
  end

  # Credits added = dollars (1 credit = $1); older orders stored credits in
  # cents, so prefer usd_amount
  def self.invoice_credits(payment)
    meta = payment.metadata.is_a?(Hash) ? payment.metadata : {}
    value = meta["usd_amount"].presence || payment.credits.presence || meta["credits"]
    BigDecimal(value.to_s).round(2)
  rescue ArgumentError
    BigDecimal("0")
  end

  # The partner's structured Address, in the standard Haitian format
  # USD ↔ HTG on the payment date: the rate stored on the order (MonCash at
  # creation, card at confirmation); today's rate only if an old order has none
  def self.exchange_rate_for(payment)
    meta = payment.metadata.is_a?(Hash) ? payment.metadata : {}
    stored = meta["exchange_rate"].presence && BigDecimal(meta["exchange_rate"].to_s)
    return stored if stored&.positive?

    CurrencyRate.current(from: "USD", to: "HTG")&.effective_rate&.then { |r| BigDecimal(r.to_s) }
  rescue ArgumentError
    nil
  end

  def self.buyer_snapshot(partner)
    {
      "name" => partner.billing_legal_name.presence || partner.name,
      "address_lines" => HaitianAddressFormat.lines_for(partner.address),
      "nif" => partner.nif.presence
    }
  end

  def filename = "#{number}.pdf"
end
