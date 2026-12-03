# frozen_string_literal: true

# app/controllers/concerns/plan_enforceable.rb
#
# Enforces prepaid credit balance on API endpoints.
# Partners buy credits (1 Credit = $1.00 USD, see CreditLedgerEntry) and
# each API call deducts credits based on its tier:
#
#   Standard ($0.10):      QR scan, status check
#   Verification ($0.45):  Identity details read with a consent (no face check)
#   Premium ($0.85):       Consents needing the face check (identity:verify,
#                          wire_transfer, crypto_*), crime, incidents
#   Transaction consents: free to send, charged once on the first read of the
#   approved data (identity/:bonid?consent_token=…), later reads free.
#   (Health, physical, civil, social, emergency-contact data: Verification price;
#    access still gated by sector + citizen consent)
#   Prices live in CreditLedgerEntry (STANDARD_COST / VERIFICATION_COST / PREMIUM_COST).
#
# Returns:
#   402 Payment Required — partner has no credits (balance = 0)
#   402 Payment Required — partner has insufficient credits for this call
#
module PlanEnforceable
  extend ActiveSupport::Concern

  included do
    before_action :enforce_credit_balance!, if: -> { @partner.present? }
    after_action  :deduct_credits!, if: -> { @partner.present? && response.successful? }
  end

  private

  # ============================================================
  # CREDIT BALANCE CHECK (before_action)
  # Ensures the partner has enough credits for this API call.
  # ============================================================
  def enforce_credit_balance!
    return if skip_plan_enforcement?

    cost = credit_cost_for_request
    return if cost.zero? # Free endpoints (bonid_lookup, certificates)

    balance = @partner.credit_balance

    if balance <= 0
      return render_plan_error(
        status: :payment_required,
        error: "No credits remaining",
        message: "Balans ou a zewo. Rechaje kont ou pou kontinye itilize API a.",
        credit_balance: 0,
        credit_cost: cost,
        top_up_url: "/partner_portal/billing"
      )
    end

    if balance < cost
      return render_plan_error(
        status: :payment_required,
        error: "Insufficient credits",
        message: "Ou bezwen #{cost} kredi pou operasyon sa a, men ou gen sèlman #{balance}. Rechaje kont ou.",
        credit_balance: balance,
        credit_cost: cost,
        tier: CreditLedgerEntry.tier_for(endpoint_key),
        top_up_url: "/partner_portal/billing"
      )
    end
  end

  # ============================================================
  # CREDIT DEDUCTION (after_action — only on success)
  # Deducts credits atomically and creates ledger entry.
  # ============================================================
  def deduct_credits!
    return if skip_plan_enforcement?

    cost = credit_cost_for_request
    return if cost.zero?

    # One charge per consent: only the request that claims it pays
    consent = billing_consent
    return if consent && !consent.claim_billing!

    bonid_param = params[:bonid].to_s.strip.presence

    @partner.deduct_credits!(
      amount: cost,
      endpoint_key: endpoint_key,
      description: deduction_description(cost, bonid_param),
      bonid: bonid_param,
      ip_address: request.remote_ip
    )

    # Set credit headers for partner visibility
    set_credit_response_headers(cost)
  rescue Partner::InsufficientCreditsError
    # Race condition: balance changed between before/after action.
    # Response already sent — log for reconciliation.
    Rails.logger.warn("[Credits] Race condition: #{@partner.slug} had insufficient credits after successful response")
  rescue => e
    Rails.logger.error("[Credits] Deduction failed for #{@partner.slug}: #{e.message}")
  end

  # ============================================================
  # HELPERS
  # ============================================================

  def credit_cost_for_request
    # Reading data with a transaction consent: charged once per consent
    if (consent = billing_consent)
      return @_credit_cost ||= (consent.billed? ? BigDecimal("0") : CreditLedgerEntry.consent_read_cost(consent))
    end

    # Pull scopes from consent (if present) or from params
    resolved_scopes = if @consent.present? && @consent.respond_to?(:scopes)
                        @consent.scopes
                      else
                        params[:scopes]
                      end

    resolved_tx_type = if @consent.present? && @consent.respond_to?(:transaction_type)
                         @consent.transaction_type
                       else
                         params[:transaction_type]
                       end

    @_credit_cost ||= CreditLedgerEntry.cost_for(
      endpoint_key,
      transaction_type: resolved_tx_type,
      scopes: resolved_scopes
    )
  end

  def endpoint_key
    @_endpoint_key ||= "#{self.class.name}##{action_name}"
  end

  # The partner's transaction consent when this request reads data with one
  # (identity/:bonid?consent_token=…). Looked up from the param, so it is
  # known in the before_action too (the action sets @consent later).
  def billing_consent
    return @_billing_consent if defined?(@_billing_consent)

    token = params[:consent_token].to_s.strip.presence
    @_billing_consent =
      if endpoint_key == "Api::V1::IdentityController#show" && token && @partner
        TransactionConsent.find_by(consent_token: token, partner_id: @partner.id)
      end
  end

  def deduction_description(cost, bonid)
    tier = CreditLedgerEntry.tier_for_cost(cost)
    bonid.present? ? "#{tier}: #{bonid}" : tier
  end

  def set_credit_response_headers(cost)
    balance = @partner.credit_balance
    response.set_header("X-BonID-Credits-Used", cost.to_s)
    response.set_header("X-BonID-Credits-Remaining", balance.to_s)
  end

  def skip_plan_enforcement?
    Rails.env.test? || oauth_endpoint?
  end

  def oauth_endpoint?
    request.path.start_with?("/oauth/")
  end

  def render_plan_error(status:, error:, message:, **extras)
    payload = {
      status: status.to_s.gsub("_", " "),
      error: error,
      message: message,
      timestamp: Time.current.iso8601
    }.merge(extras)

    sign_response(payload) if respond_to?(:sign_response, true)
    render json: payload, status: status
  end
end
