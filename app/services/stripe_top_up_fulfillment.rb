# frozen_string_literal: true

# Credits a partner's wallet for a paid Stripe Checkout Session (card or USDC top-up).
# Called by the Stripe webhook (checkout.session.completed / async succeeded)
# and, as a fallback, by the Credits page when the partner returns before the
# webhook arrives. Safe to call any number of times for the same session:
#   * the PartnerPayment row is locked, and a completed one is left alone
#   * the ledger has a unique index on top-up transaction_id (= session id)
# The amount credited is what Stripe charged (amount_total), never a value
# from the browser. 1 credit = $1.00.
class StripeTopUpFulfillment
  Result = Struct.new(:status, :payment, :credits, keyword_init: true)

  def self.call(session) = new(session).call

  def initialize(session)
    @session = session
  end

  def call
    payment = find_payment
    return Result.new(status: :unknown_session) unless payment
    return Result.new(status: :not_paid, payment: payment) unless @session.payment_status.to_s == "paid"
    return Result.new(status: :wrong_currency, payment: payment) unless @session.currency.to_s.downcase == "usd"

    credits = BigDecimal(@session.amount_total.to_s) / 100
    return Result.new(status: :not_paid, payment: payment) unless credits.positive?

    fulfilled = false
    payment.with_lock do
      next if payment.completed?

      payment.partner.top_up_credits!(
        amount: credits,
        payment_method: "stripe",
        transaction_id: @session.id,
        description: "+$#{'%.2f' % credits} Credits (#{payment.stablecoin? ? 'USDC' : 'Card'})"
      )
      rate = CurrencyRate.current(from: "USD", to: "HTG")&.effective_rate
      meta = (payment.metadata.is_a?(Hash) ? payment.metadata : {}).merge("exchange_rate" => rate&.to_s)
      payment.update!(status: "completed", paid_at: Time.current, credits: credits, amount: credits,
                      transaction_id: @session.payment_intent.presence || @session.id, metadata: meta)
      fulfilled = true
    end

    return Result.new(status: :already_fulfilled, payment: payment, credits: payment.credits) unless fulfilled

    # Only after the credit is committed
    issue_invoice(payment)
    Partners::BillingMailer.credit_receipt(payment.partner, payment, credits, payment.partner.reload.credit_balance).deliver_later
    Result.new(status: :fulfilled, payment: payment, credits: credits)
  rescue ActiveRecord::RecordNotUnique
    # A concurrent delivery already credited this session
    Result.new(status: :already_fulfilled, payment: payment&.reload)
  end

  # A session that expired or whose async payment failed: mark the order failed
  def self.fail!(session, reason:)
    payment = PartnerPayment.find_by(stripe_session_id: session.id)
    payment&.with_lock { payment.fail!(reason: reason) if payment.pending? }
    payment
  end

  private

  # The facture (once seller details are configured). Never undoes a credit.
  def issue_invoice(payment)
    Invoice.issue_for!(payment)
  rescue StandardError => e
    Rails.logger.error("[StripeTopUpFulfillment] invoice for #{payment.order_id} failed: #{e.class}: #{e.message}")
  end

  def find_payment
    by_session = PartnerPayment.stripe.find_by(stripe_session_id: @session.id)
    return by_session if by_session

    # Fallback (session id not saved yet): the order id we gave Stripe, but
    # only if that order isn't tied to a different session
    payment = PartnerPayment.stripe.find_by(id: @session.client_reference_id.presence || metadata("payment_id"))
    return nil unless payment && (payment.stripe_session_id.blank? || payment.stripe_session_id == @session.id)

    payment.update_column(:stripe_session_id, @session.id) if payment.stripe_session_id.blank?
    payment
  end

  def metadata(key)
    meta = @session.metadata
    meta.respond_to?(:[]) ? meta[key] : nil
  rescue StandardError
    nil
  end
end
