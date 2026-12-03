# frozen_string_literal: true

# CreditLedgerEntry
#
# Immutable ledger of all credit transactions for a partner.
# Every top-up and every API deduction gets a row here.
#
# 1 Credit = $1.00 USD
# Stored as decimal(10,2) — use BigDecimal for all arithmetic.
#
class CreditLedgerEntry < ApplicationRecord
  belongs_to :partner

  # Entry types
  ENTRY_TYPES = %w[top_up deduction bonus refund adjustment free_lookup].freeze

  validates :amount, presence: true, numericality: true
  validates :amount, numericality: { other_than: 0 }, unless: -> { entry_type == "free_lookup" }
  validates :balance_after, presence: true, numericality: { greater_than_or_equal_to: 0 }
  validates :entry_type, presence: true, inclusion: { in: ENTRY_TYPES }

  # ============================================================
  # SCOPES
  # ============================================================
  scope :recent,         -> { order(created_at: :desc) }
  scope :top_ups,        -> { where(entry_type: "top_up") }
  scope :deductions,     -> { where(entry_type: "deduction") }
  scope :free_lookups,   -> { where(entry_type: "free_lookup") }
  scope :refunds,        -> { where(entry_type: "refund") }
  scope :portal_lookups, -> { where(endpoint_key: PORTAL_LOOKUP_ENDPOINT) }
  scope :this_month,     -> { where("created_at >= ?", Time.current.beginning_of_month) }
  scope :today,          -> { where("created_at >= ?", Time.current.beginning_of_day) }

  # ============================================================
  # CREDIT COST MAP
  # Three tiers on sale in v1 (prices: STANDARD_COST / VERIFICATION_COST /
  # PREMIUM_COST below). 1 credit = $1.00.
  #
  #   Standard:      $0.10 — basic lookups (QR scan, status, portal lookup)
  #   Verification:  $0.45 — identity details read with a consent (no face
  #                          check), and sector-authorized health, physical,
  #                          civil, social and emergency-contact data
  #   Premium:       $0.85 — consents that need the face check
  #                          (identity:verify, wire_transfer, crypto_*),
  #                          crime, incidents
  #
  # Transaction consents are charged ONCE: on the partner's first successful
  # read of the approved data (IdentityController#show with consent_token).
  # Sending the request is free, so declined/expired requests cost nothing,
  # and later reads with the same consent are free.
  # ============================================================
  # One-time trial: each partner's first 25 dashboard lookups (partner + agent
  # portals) are free, once, for onboarding. Counted from the ledger's
  # free_lookup rows, so no extra column.
  TRIAL_PORTAL_LOOKUPS = 25
  PORTAL_LOOKUP_ENDPOINT = "PartnerPortal::BonidLookupsController#create"

  # Where a charge came from, for the partner's History ("API · Identity
  # lookup", "Portal · BonID lookup"). Keys are partner_portal.credits.source_*.
  SOURCE_KEYS = {
    PORTAL_LOOKUP_ENDPOINT                             => "portal_lookup",
    "Api::V1::QrScanController#verify"                 => "api_qr_verify",
    "Api::V1::IdentityController#status"               => "api_identity_status",
    "Api::V1::IdentityController#show"                 => "api_identity_show",
    "Api::V1::TransactionConsentsController#create"    => "api_transaction_consent",
    "Api::V1::ConsentsController#request_consent"      => "api_request_consent",
    "Api::V1::VerificationsController#verify_identity" => "api_verify_identity",
    "Api::V1::CrimeStatusController#show"              => "api_crime_status",
    "Api::V1::IncidentReportsController#index"         => "api_incident_reports",
    "Api::V1::IncidentReportsController#certificate"   => "api_incident_certificate",
    "Api::V1::OfficerComplaintsController#summary"     => "api_officer_complaints"
  }.freeze

  # nil for entries with no endpoint (top-ups, bonuses, refunds…).
  def source_key
    return nil if endpoint_key.blank?

    SOURCE_KEYS[endpoint_key] || (endpoint_key.start_with?("Api::") ? "api_other" : nil)
  end

  # ── v1 prices (2026-11-29), the single source for every charge and every
  #    price shown to partners. 1 credit = $1.00. ──
  STANDARD_COST     = BigDecimal("0.10")
  VERIFICATION_COST = BigDecimal("0.45")
  PREMIUM_COST      = BigDecimal("0.85")

  CREDIT_COSTS = {
    # ── Standard ──
    "Api::V1::QrScanController#verify"            => STANDARD_COST,
    "Api::V1::IdentityController#status"           => STANDARD_COST,
    "PartnerPortal::BonidLookupsController#create" => STANDARD_COST,
    "Api::V1::PublicController#bonid_lookup"        => BigDecimal("0"),
    "Api::V1::CertificatesController#verify"        => BigDecimal("0"),
    "Api::V1::CertificatesController#public_key"    => BigDecimal("0"),


    # ── Verification ──
    "Api::V1::IdentityController#show"              => VERIFICATION_COST,
    # Free to send; the consent is charged on its first read (see above)
    "Api::V1::TransactionConsentsController#create"  => BigDecimal("0"),
    "Api::V1::ConsentsController#request_consent"    => VERIFICATION_COST,

    # ── Premium ──
    "Api::V1::VerificationsController#verify_identity" => PREMIUM_COST,
    "Api::V1::CrimeStatusController#show"            => PREMIUM_COST,
    "Api::V1::IncidentReportsController#index"       => PREMIUM_COST,
    "Api::V1::IncidentReportsController#certificate" => PREMIUM_COST,
    "Api::V1::OfficerComplaintsController#summary"   => PREMIUM_COST
  }.freeze

  # ── Health / physical and civil / social / emergency-contact data ──
  # No separate tier in v1: charged at the Verification price. Access is
  # still gated by the partner's sector and the citizen's consent
  # (TransactionConsent sector rules).
  HEALTH_BIOMETRIC_SCOPES = %w[health physical].freeze
  CIVIL_SOCIAL_SCOPES     = %w[civil social emergency_contacts].freeze
  VERIFICATION_DATA_SCOPES = (HEALTH_BIOMETRIC_SCOPES + CIVIL_SOCIAL_SCOPES).freeze

  # ── Crypto transaction type override ──
  CRYPTO_TRANSACTION_TYPES = %w[
    crypto_buy crypto_sell crypto_transfer crypto_swap crypto_kyc
  ].freeze

  CRYPTO_CREDIT_COST = PREMIUM_COST

  # ── Health-sector transaction types (Verification price) ──
  HEALTH_TRANSACTION_TYPES = %w[
    medical_consultation pharmacy_check insurance_claim
    health_screening organ_donor_check blood_type_check
  ].freeze

  # ── Civil-sector transaction types (Verification price) ──
  CIVIL_TRANSACTION_TYPES = %w[
    civil_registry family_verification inheritance_check
    social_trust_score emergency_contact_lookup lending_kyc
  ].freeze

  VERIFICATION_TRANSACTION_TYPES = (HEALTH_TRANSACTION_TYPES + CIVIL_TRANSACTION_TYPES).freeze

  # Tiers on sale in v1, shown to partners (Credits & Billing, public pricing,
  # low-balance email)
  ACTIVE_TIERS = [ "Standard", "Verification", "Premium" ].freeze

  def self.active_tiers = CREDIT_TIERS.slice(*ACTIVE_TIERS)

  CREDIT_TIERS = {
    "Standard"           => { cost: STANDARD_COST, endpoints: "QR scan, BonID status check, portal lookup" },
    "Verification"       => { cost: VERIFICATION_COST, endpoints: "Identity details with consent (charged once per consent), and sector-authorized health, civil, social and emergency-contact data" },
    "Premium"            => { cost: PREMIUM_COST, endpoints: "Consents with a face check (identity:verify, wire transfer, crypto), crime status, incident reports" }
  }.freeze

  # ============================================================
  # LOOKUPS
  # ============================================================
  # Endpoints that are always free, whatever the type or scopes
  FREE_ENDPOINTS = %w[Api::V1::TransactionConsentsController#create].freeze

  # Price of reading a transaction consent's data (charged once per consent)
  def self.consent_read_cost(consent)
    return PREMIUM_COST if consent.face_check_required? # identity:verify, wire_transfer, crypto_*

    cost_for("Api::V1::IdentityController#show",
             transaction_type: consent.transaction_type, scopes: consent.scopes)
  end

  # Tier name for a price ("Premium" for 0.85…)
  def self.tier_for_cost(cost)
    return "Free" if cost.to_d.zero?

    CREDIT_TIERS.find { |_, tier| tier[:cost] == cost.to_d }&.first || "Premium"
  end

  def self.cost_for(controller_action_key, transaction_type: nil, scopes: nil)
    return BigDecimal("0") if FREE_ENDPOINTS.include?(controller_action_key)

    # Crypto transactions always cost Premium
    return CRYPTO_CREDIT_COST if transaction_type.present? && CRYPTO_TRANSACTION_TYPES.include?(transaction_type)

    # Health / civil transaction types → Verification price
    return VERIFICATION_COST if VERIFICATION_TRANSACTION_TYPES.include?(transaction_type.to_s)

    # Consent / verification calls for only health, physical, civil, social
    # or emergency-contact data → Verification price (never a cheaper endpoint
    # price, never a separate tier)
    if scopes.present?
      list = (scopes.is_a?(String) ? scopes.split(/[\s,]+/) : Array(scopes)).map { |sc| sc.to_s.strip }.reject(&:empty?)
      if list.any? && (list - VERIFICATION_DATA_SCOPES).empty?
        return [ CREDIT_COSTS.fetch(controller_action_key, 0), VERIFICATION_COST ].max
      end
    end

    CREDIT_COSTS.fetch(controller_action_key, 0)
  end

  # The tier whose price this action costs (from CREDIT_TIERS, so it
  # follows any price change)
  def self.tier_for(controller_action_key)
    cost = cost_for(controller_action_key).to_d
    return "Free" if cost.zero?

    CREDIT_TIERS.find { |_, tier| tier[:cost] == cost }&.first || "Premium"
  end

  # ============================================================
  # DISPLAY HELPERS
  # ============================================================
  def top_up?
    amount.positive?
  end

  def deduction?
    amount.negative?
  end

  def formatted_amount
    return "0 (free)" if amount.zero?
    formatted = sprintf("%.2f", amount.abs)
    top_up? ? "+#{formatted}" : "-#{formatted}"
  end

  def free_lookup?
    entry_type == "free_lookup"
  end

  def usd_equivalent
    amount.abs.to_d.round(2)
  end
end
