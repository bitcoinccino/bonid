# frozen_string_literal: true

# app/controllers/partner_portal/credits_controller.rb
#
# Prepaid credit wallet for partners.
# Like recharging a Natcom/Digicel phone — buy credits, use them for API calls.
#
# 1 Credit = $1.00 USD
#
# Top-up packages:
#   +50 Credits   = $50  (≈ 7,500 HTG)
#   +100 Credits  = $100 (≈ 15,000 HTG)
#   +500 Credits  = $500 (≈ 75,000 HTG)
#   +Custom
#
class PartnerPortal::CreditsController < PartnerPortal::BaseController
  before_action :require_partner_admin!, only: [:top_up, :reconcile]

  # ============================================================
  # GET /partner_portal/credits — Credits & Billing (one page)
  #   Wallet  · balance, free lookups left today, runway
  #   Top up  · packages / custom ($10–$10,000, same as #top_up) + pending MonCash
  #   Prices  · one table: tier, covers, price per call, calls the balance covers
  #   History · tabs: charges (ledger) | payments (top-up orders, was /billing)
  # ============================================================
  PAYMENT_STATUSES = %w[completed pending failed refunded].freeze
  PAYMENT_METHODS  = %w[moncash stripe].freeze

  def show
    @partner = @current_partner
    # Back from Stripe: credit first (if the webhook is late), so the wallet below is current
    @stripe_return = stripe_return_status if params[:stripe_session].present?
    @balance = @partner.reload.credit_balance.to_d

    @rate = CurrencyRate.current(from: "USD", to: "HTG")
    @htg_rate = @rate&.effective_rate || 150.0
    @packages = top_up_packages

    @free_left = @partner.free_portal_lookups_remaining
    @free_total = CreditLedgerEntry::TRIAL_PORTAL_LOOKUPS

    # Runway: balance ÷ average daily paid spend over 30 days (nil = no paid usage)
    spent_30 = @partner.credit_ledger_entries.deductions.where(created_at: 30.days.ago..).sum(:amount).abs.to_d
    @spent_30 = spent_30
    @runway_days = spent_30.positive? ? (@balance / (spent_30 / 30)).floor : nil

    @tiers = CreditLedgerEntry.active_tiers.map do |name, tier|
      { key: name.parameterize(separator: "_"), cost: tier[:cost], covers: (@balance / tier[:cost]).floor }
    end

    @pending_payments = @partner.partner_payments
                               .where(payment_method: "moncash", status: "pending")
                               .where("created_at > ?", 24.hours.ago)
                               .order(created_at: :desc)

    @stats = {
      spent_today: @partner.credit_ledger_entries.deductions.today.sum(:amount).abs,
      spent_month: @partner.credits_used_this_month,
      added_month: @partner.credits_added_this_month
    }

    @tab = params[:tab] == "payments" ? "payments" : "charges"
    if @tab == "payments"
      @status = params[:status].presence_in(PAYMENT_STATUSES)
      @method = params[:method].presence_in(PAYMENT_METHODS)
      scope = @partner.partner_payments.includes(:invoice).recent
      scope = scope.where(status: @status) if @status
      scope = scope.where(payment_method: @method) if @method
      @payments = scope.page(params[:page]).per(25)
    else
      @activity = @partner.credit_ledger_entries.recent.page(params[:page]).per(25)
    end
  end

  # Back from Stripe Checkout (success_url). The webhook usually credits the
  # wallet first; if it hasn't yet, ask Stripe for the session and fulfil it
  # here (same idempotent service). Returns :added, :confirming or nil.
  def stripe_return_status
    payment = @partner.partner_payments.stripe.find_by(stripe_session_id: params[:stripe_session].to_s)
    return nil unless payment
    return :added if payment.completed?

    session = Stripe::Checkout::Session.retrieve(payment.stripe_session_id)
    result = StripeTopUpFulfillment.call(session)
    if %i[fulfilled already_fulfilled].include?(result.status)
      :added
    else
      :confirming
    end
  rescue Stripe::StripeError => e
    Rails.logger.warn("[Credits#show] Stripe session check failed: #{e.message}")
    :confirming
  end
  private :stripe_return_status

  # ============================================================
  # POST /partner_portal/credits/top_up
  # Initiates a credit purchase via MonCash or Stripe
  # ============================================================
  def top_up
    partner = current_partner_admin.partner
    credits = BigDecimal(params[:credits].to_s)
    payment_method = params[:payment_method].to_s.downcase

    # Validate credit amount ($10 min, $10,000 max)
    unless credits >= BigDecimal("10") && credits <= BigDecimal("10000")
      redirect_to partner_portal_credits_path, alert: "Chwazi yon kantite kredi ant $10 ak $10,000."
      return
    end

    usd_amount = credits.round(2) # 1 credit = $1.00

    case payment_method
    when "moncash"
      top_up_moncash(partner, credits, usd_amount)
    when "stripe"
      top_up_stripe(partner, credits, usd_amount)
    when "stablecoin"
      if PartnerPayment.stablecoin_enabled?
        top_up_stripe(partner, credits, usd_amount, stablecoin: true)
      else
        redirect_to partner_portal_credits_path, alert: "Peman an stablecoin poko disponib."
      end
    else
      redirect_to partner_portal_credits_path, alert: "Chwazi yon metòd peman (MonCash oswa Stripe)."
    end
  end

  # ============================================================
  # POST /partner_portal/credits/reconcile
  # Manual MonCash reconciliation — "I paid but didn't get credits"
  # ============================================================
  def reconcile
    partner = current_partner_admin.partner
    order_id = params[:order_id].to_s.strip

    payment = partner.partner_payments.find_by(order_id: order_id, status: "pending", payment_method: "moncash")

    unless payment
      redirect_to partner_portal_credits_path, alert: "Pa jwenn peman sa a oswa li deja konplete."
      return
    end

    # Rate limit: max 3 attempts
    if payment.reconciliation_attempts.to_i >= 3
      redirect_to partner_portal_credits_path, alert: "Limit rekonsiliasyon atenn. Kontakte sipò."
      return
    end

    begin
      service = MoncashPaymentService.new
      result = service.verify_payment(order_id: order_id)

      payment.update!(
        reconciliation_attempts: payment.reconciliation_attempts.to_i + 1,
        reconciled_at: result[:success] ? Time.current : nil,
        reconciled_by: result[:success] ? "partner" : nil
      )

      if result[:success]
        # Credits were added by MoncashPaymentService#activate_credit_top_up
        redirect_to partner_portal_credits_path, notice: "Peman verifye! Kredi yo ajoute nan kont ou."
      else
        redirect_to partner_portal_credits_path, alert: "MonCash pa konfime peman sa a ankò. Eseye ankò pita."
      end
    rescue MoncashPaymentService::PaymentError => e
      payment.update!(
        reconciliation_attempts: payment.reconciliation_attempts.to_i + 1,
        last_reconciliation_error: e.message
      )
      redirect_to partner_portal_credits_path, alert: "Erè rekonsiliasyon: #{e.message}"
    end
  end

  private

  # ============================================================
  # TOP-UP PACKAGES
  # Dynamic HTG pricing from CurrencyRate
  # ============================================================
  def top_up_packages
    rate = CurrencyRate.current(from: "USD", to: "HTG")
    htg_rate = rate&.effective_rate || 150.0

    [
      { credits: BigDecimal("50"),  usd: 50,  htg: (50 * htg_rate).round(0) },
      { credits: BigDecimal("100"), usd: 100, htg: (100 * htg_rate).round(0) },
      { credits: BigDecimal("500"), usd: 500, htg: (500 * htg_rate).round(0) }
    ]
  end

  # ============================================================
  # MonCash Top-Up
  # ============================================================
  def top_up_moncash(partner, credits, usd_amount)
    rate = CurrencyRate.current(from: "USD", to: "HTG")
    htg_amount = rate ? (usd_amount * rate.effective_rate).round(2) : (usd_amount * 150.0).round(2)

    payment = PartnerPayment.create!(
      partner: partner,
      payment_method: "moncash",
      amount: htg_amount,
      currency: "HTG",
      status: "pending",
      payment_type: "top_up",
      metadata: {
        credits: credits,
        usd_amount: usd_amount,
        exchange_rate: rate&.effective_rate,
        initiated_at: Time.current.iso8601
      }
    )

    service = MoncashPaymentService.new
    result = service.create_payment_for_credits(partner: partner, payment: payment, amount_htg: htg_amount)

    redirect_to result[:redirect_url], allow_other_host: true
  rescue MoncashPaymentService::PaymentError => e
    Rails.logger.error("[Credits#top_up_moncash] #{e.message}")
    redirect_to partner_portal_credits_path, alert: "MonCash pa disponib pou kounye a. Tanpri itilize Stripe oswa eseye ankò pita."
  end


  # ============================================================
  # Stripe Top-Up
  # ============================================================
  # Card top-up. The pending order is saved BEFORE the redirect (so it shows
  # under Payments and the webhook can find it); credits are only added by
  # StripeTopUpFulfillment once Stripe reports the session paid.
  # stablecoin: true opens the same Checkout with USDC as the only method
  # (Stripe settles it to the account in USD). Card otherwise.
  def top_up_stripe(partner, credits, usd_amount, stablecoin: false)
    stripe_customer_id = stripe_customer_for(partner)

    payment = PartnerPayment.create!(
      partner: partner,
      payment_method: "stripe",
      amount: usd_amount,
      currency: "USD",
      status: "pending",
      payment_type: "top_up",
      metadata: { credits: credits, usd_amount: usd_amount, initiated_at: Time.current.iso8601,
                  initiated_by: current_partner_admin&.id, rail: (stablecoin ? "stablecoin" : "card") }
    )

    session = Stripe::Checkout::Session.create(
      customer: stripe_customer_id,
      payment_method_types: [ stablecoin ? "crypto" : "card" ],
      line_items: [ {
        price_data: {
          currency: "usd",
          unit_amount: (usd_amount * 100).to_i,
          # Shown on Checkout's left panel, in the partner's language: which
          # account is being funded and a short order reference (the full
          # order number is in metadata and on the invoice PDF)
          product_data: {
            name: t("partner_portal.credits.checkout.name"),
            description: t("partner_portal.credits.checkout.description",
                           credits: checkout_credit_count(credits), partner: partner.name,
                           ref: payment.short_reference)
          }
        },
        quantity: 1
      } ],
      mode: "payment",
      # Checkout's own labels; Stripe has no Kreyòl, so ht follows the browser
      locale: (%w[en fr].include?(I18n.locale.to_s) ? I18n.locale.to_s : "auto"),
      # One line above the Pay button; crypto can take minutes to confirm
      custom_text: { submit: { message: t("partner_portal.credits.checkout.submit_notice", partner: partner.name) } },
      # Shown in the Stripe Dashboard's Description column, for reconciling payouts
      payment_intent_data: {
        description: "BonID credits top-up — #{partner.name} (#{payment.order_id})",
        metadata: { order_number: payment.order_id, payment_id: payment.id }
      },
      client_reference_id: payment.id.to_s,
      # {CHECKOUT_SESSION_ID} must reach Stripe unescaped; it fills it in
      success_url: stripe_success_url,
      cancel_url: partner_portal_credits_url(cancel: true),
      metadata: { payment_id: payment.id, partner_id: partner.id, credits: credits, type: "credit_top_up",
                  order_number: payment.order_id }
    )
    payment.update!(stripe_session_id: session.id, payment_token: session.id)

    redirect_to session.url, allow_other_host: true
  rescue Stripe::StripeError => e
    payment&.fail!(reason: e.message)
    Rails.logger.error("[Credits#top_up_stripe] Stripe error: #{e.message}")
    redirect_to partner_portal_credits_path, alert: "Erè Stripe: #{e.message}"
  end

  # "10" for whole amounts, "12.50" otherwise ("12,50" in French)
  def checkout_credit_count(credits)
    return credits.to_i.to_s if credits == credits.to_i
    text = format("%.2f", credits)
    I18n.locale.to_s == "fr" ? text.tr(".", ",") : text
  end

  # Where Stripe sends the partner back. {CHECKOUT_SESSION_ID} must reach
  # Stripe unescaped, so it can't go through the URL helper, and the helper's
  # URL may already have a query (?lang=en): add it with "&" then.
  def stripe_success_url
    base = partner_portal_credits_url
    "#{base}#{base.include?('?') ? '&' : '?'}stripe_session={CHECKOUT_SESSION_ID}"
  end

  # The saved customer, or a new one if it's gone from this Stripe account
  # (deleted, or the keys now point to a different account)
  def stripe_customer_for(partner)
    if partner.stripe_customer_id.present?
      begin
        customer = Stripe::Customer.retrieve(partner.stripe_customer_id)
        return customer.id unless customer.respond_to?(:deleted) && customer.deleted
      rescue Stripe::InvalidRequestError => e
        raise unless e.code.to_s == "resource_missing"
      end
    end
    create_stripe_customer!(partner)
  end

  def create_stripe_customer!(partner)
    admin = partner.partner_admin_user
    customer = Stripe::Customer.create(
      email: admin&.email || partner.email,
      name: partner.name,
      metadata: { partner_id: partner.id, partner_slug: partner.slug }
    )
    partner.update!(stripe_customer_id: customer.id)
    customer.id
  end

  def require_partner_admin!
    unless partner_admin_signed_in?
      redirect_to new_partner_admin_session_path(return_to: request.fullpath),
                  alert: "Ou dwe konekte kòm Admin Patnè."
    end
  end

  def current_partner_admin
    warden.authenticate(scope: :partner_admin)
  end

  def partner_admin_signed_in?
    !!current_partner_admin
  end
end
