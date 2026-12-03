# frozen_string_literal: true

require "bcrypt"

class TransactionConsent < ApplicationRecord
  belongs_to :citizen, class_name: "User"
  belongs_to :partner

  # Real-time citizen bell — fires on create and on status flips so the
  # citizen sees both new transaction requests and their resolution.
  after_create_commit :broadcast_alert_to_citizen
  after_update_commit :broadcast_alert_to_citizen, if: :saved_change_to_status?

  def broadcast_alert_to_citizen
    Citizens::AlertBroadcastJob.perform_later(citizen_id) if citizen_id
  end

  # ============================================================
  # CONSTANTS
  # ============================================================
  MAX_OTP_ATTEMPTS = 5

  TTL_BY_TYPE = {
    # ── Financial ──
    "account_opening"    => 15.minutes,
    "wire_transfer"      => 5.minutes,
    "p2p_transfer"       => 5.minutes,
    "remittance"         => 10.minutes,
    "bill_payment"       => 5.minutes,
    "merchant_payment"   => 5.minutes,
    "cash_out"           => 5.minutes,
    "cash_in"            => 5.minutes,
    "mobile_topup"       => 5.minutes,
    "loan_application"   => 15.minutes,
    # ── Identity & Compliance ──
    "kyc_check"          => 10.minutes,
    "balance_inquiry"    => 5.minutes,
    "age_verification"   => 10.minutes,
    # ── Documents & Services ──
    "card_issuance"      => 15.minutes,
    "insurance_claim"    => 15.minutes,
    "document_signing"   => 15.minutes,
    # ── Government (Haiti-specific) ──
    "civil_registry"     => 15.minutes,  # Archives Nationales — birth, marriage, death certificates
    "tax_service"        => 15.minutes,  # DGI — Matricule Fiscale, property taxes
    "identity_issuance"  => 15.minutes,  # ONI / Passport — CIN renewal, passport status
    "land_registry"      => 15.minutes,  # ONACA — property ownership verification
    "voter_status"       => 10.minutes,  # CEP — voter identity verification
    "judicial_record"    => 15.minutes,  # Tribunals — Casier Judiciaire (police record)
    # ── Crypto / Blockchain ──
    "crypto_buy"         => 5.minutes,   # Fiat-to-crypto on-ramp — high risk, full KYC + source of funds
    "crypto_sell"        => 5.minutes,   # Crypto-to-fiat off-ramp — AML reporting required
    "crypto_transfer"    => 10.minutes,  # Peer-to-peer on-chain — Travel Rule for transfers > $1000
    "crypto_swap"        => 10.minutes,  # Token-to-token exchange — no fiat, lower risk
    "crypto_kyc"         => 15.minutes,  # Exchange onboarding — enhanced due diligence (EDD)
    # ── Diplomacy / Embassies (US, CA, FR, BR) ──
    "consular_id"        => 15.minutes,  # Embassy — consular ID issuance / renewal
    "passport_renewal"   => 15.minutes,  # Embassy — passport renewal for diaspora
    "citizen_services"   => 15.minutes,  # Embassy — notarization, birth registration abroad
    "visa_processing"    => 15.minutes,  # Embassy — visa application identity check
    "diaspora_verify"    => 10.minutes,  # Embassy — verify Haitian identity for foreign services
    # ── Health & Biometric ──
    "medical_consultation"  => 15.minutes,  # Hospital/clinic — patient identity + health profile
    "pharmacy_check"        => 10.minutes,  # Pharmacy — medication & allergy verification
    "health_screening"      => 15.minutes,  # Lab — blood type, conditions, screening data
    "organ_donor_check"     => 10.minutes,  # Registry — organ donor status verification
    "blood_type_check"      => 10.minutes,  # Emergency — quick blood type lookup
    # ── Civil & Social ──
    "family_verification"      => 15.minutes,  # Family records — spouse, dependents, relationships
    "inheritance_check"        => 15.minutes,  # Notary — inheritance & succession verification
    "social_trust_score"       => 10.minutes,  # Social profile — trust score & endorsements
    "emergency_contact_lookup" => 5.minutes,   # Emergency services — contact persons
    "lending_kyc"              => 15.minutes   # Microfinance — civil records for lending decisions
  }.freeze

  DEFAULT_TTL = 10.minutes

  # Types that move money or value. Their consent tokens are one-time use
  # (burn-after-read): the partner can pull identity data once, then the
  # token is spent. Enforced on create, so partners can't opt out.
  MONEY_MOVEMENT_TYPES = %w[
    wire_transfer p2p_transfer remittance bill_payment merchant_payment
    cash_out cash_in mobile_topup
    crypto_buy crypto_sell crypto_transfer crypto_swap
  ].freeze

  # ── Currencies ──
  # Fiat a Haitian partner realistically settles in: gourdes, plus the
  # diaspora corridors (US, Canada, France/EU, Dominican Republic).
  FIAT_CURRENCIES = %w[HTG USD CAD EUR DOP].freeze
  # Crypto assets — accepted only on crypto_* transaction types.
  CRYPTO_CURRENCIES = %w[BTC ETH USDC USDT].freeze
  CRYPTO_TYPES = %w[crypto_buy crypto_sell crypto_transfer crypto_swap crypto_kyc].freeze

  # High-risk types: approval needs the live face check, no 6-digit code
  # fallback (a stolen phone + email session must not be enough).
  FACE_CHECK_ONLY_TYPES = (%w[wire_transfer] + CRYPTO_TYPES).freeze
  # Max decimal places: cents for fiat, satoshis (8) for crypto.
  FIAT_DECIMALS   = 2
  CRYPTO_DECIMALS = 8
  VALID_TRANSACTION_TYPES = TTL_BY_TYPE.keys.freeze

  # ============================================================
  # SECTOR-BASED TRANSACTION TYPE DEFAULTS
  # Admins can override per-partner; these are convenient defaults.
  # ============================================================
  DEFAULT_TRANSACTION_TYPES_BY_SECTOR = {
    "finance" => %w[
      account_opening wire_transfer p2p_transfer remittance
      bill_payment merchant_payment cash_out cash_in mobile_topup
      loan_application kyc_check balance_inquiry
    ],
    "government" => %w[
      civil_registry tax_service identity_issuance land_registry
      voter_status judicial_record document_signing
      age_verification kyc_check insurance_claim
    ],
    "law_enforcement" => %w[
      kyc_check age_verification judicial_record voter_status
    ],
    "cryptocurrency" => %w[
      crypto_buy crypto_sell crypto_transfer crypto_swap crypto_kyc
      kyc_check p2p_transfer balance_inquiry
    ],
    "diplomacy" => %w[
      consular_id passport_renewal citizen_services visa_processing
      diaspora_verify kyc_check identity_issuance
    ],
    "healthcare" => %w[
      medical_consultation pharmacy_check health_screening
      organ_donor_check blood_type_check insurance_claim
    ],
    "civil" => %w[
      civil_registry family_verification inheritance_check
      social_trust_score emergency_contact_lookup lending_kyc
    ],
    "default" => %w[
      p2p_transfer merchant_payment mobile_topup bill_payment
      cash_out cash_in balance_inquiry
    ]
  }.freeze

  FINANCE_SECTORS = %w[
    banking microfinance credit_union fintech insurance cryptocurrency
  ].freeze

  GOVERNMENT_SECTORS = %w[
    municipality ministry customs immigration
  ].freeze

  LAW_ENFORCEMENT_SECTORS = %w[pnh law_enforcement].freeze

  DIPLOMACY_SECTORS = %w[embassy consulate international_org embassy_services].freeze

  HEALTHCARE_SECTORS = %w[hospital clinic pharmacy laboratory health_ngo].freeze

  CIVIL_SECTORS = %w[notary ngo microfinance social_services community_org].freeze

  # Which group a partner's sector belongs to. Order matters: a sector in
  # two lists (microfinance) resolves to the first match (finance).
  def self.sector_group(sector)
    s = sector.to_s.downcase
    if FINANCE_SECTORS.include?(s)            then "finance"
    elsif GOVERNMENT_SECTORS.include?(s)      then "government"
    elsif LAW_ENFORCEMENT_SECTORS.include?(s) then "law_enforcement"
    elsif DIPLOMACY_SECTORS.include?(s)       then "diplomacy"
    elsif HEALTHCARE_SECTORS.include?(s)      then "healthcare"
    elsif CIVIL_SECTORS.include?(s)           then "civil"
    else "default"
    end
  end

  def self.default_types_for_sector(sector)
    DEFAULT_TRANSACTION_TYPES_BY_SECTOR[sector_group(sector)]
  end

  # ── Consent scopes (what details a partner may ask the citizen for) ──
  # Every scope IdentityController#filter_response_by_consent_scopes knows.
  CONSENT_SCOPES = %w[
    profile address email phone identity:verify identity:details
    civil health physical tax emergency_contacts social
  ].freeze

  # What each sector group may request. Least privilege: a bank never
  # needs health records, a pharmacy never needs a tax ID. identity:details
  # (everything) is in no default set.
  DEFAULT_SCOPES_BY_SECTOR = {
    "finance"         => %w[profile address email phone identity:verify],
    "government"      => %w[profile address email phone identity:verify civil tax],
    "law_enforcement" => %w[profile address phone identity:verify physical civil],
    # social: U.S. visa forms (DS-160/DS-260) ask for 5 years of social
    # media handles; embassies may request them with citizen consent.
    "diplomacy"       => %w[profile address email phone identity:verify civil social],
    "healthcare"      => %w[profile address phone identity:verify health physical emergency_contacts],
    "civil"           => %w[profile address email phone civil emergency_contacts],
    "default"         => %w[profile phone]
  }.freeze

  def self.default_scopes_for_sector(sector)
    DEFAULT_SCOPES_BY_SECTOR[sector_group(sector)]
  end

  # ============================================================
  # ENUMS
  # ============================================================
  enum :status, { pending: 0, approved: 1, denied: 2, expired: 3 }

  # ============================================================
  # VALIDATIONS
  # ============================================================
  validates :consent_token, presence: true, uniqueness: true
  validates :transaction_type, presence: true, inclusion: { in: VALID_TRANSACTION_TYPES }
  validates :expires_at, presence: true
  validates :amount, numericality: { greater_than: 0 }, allow_nil: true
  validate  :currency_allowed_for_type
  validate  :citizen_identity_verified, on: :create
  validate  :scopes_allowed_for_partner, on: :create
  validate  :amount_precision_matches_currency
  validates :reference_id, uniqueness: { scope: [:citizen_id, :partner_id] },
            allow_blank: true

  # ============================================================
  # LIFECYCLE
  # ============================================================
  before_validation :normalize_currency
  before_validation :generate_consent_token, on: :create
  before_validation :set_expiry, on: :create
  before_validation :apply_one_time_use_for_money, on: :create
  before_save :expire_if_due

  # ============================================================
  # SCOPES
  # ============================================================
  scope :active, -> { where(status: :pending).where("expires_at > ?", Time.current) }

  # ============================================================
  # OTP VERIFICATION
  # ============================================================
  def otp_valid?(code)
    return false if otp_digest.blank? || code.blank?
    return false if otp_attempts >= MAX_OTP_ATTEMPTS
    return false if otp_expired?

    BCrypt::Password.new(otp_digest).is_password?(code.to_s)
  end

  def otp_expired?
    otp_expires_at.present? && otp_expires_at < Time.current
  end

  def increment_otp_attempts!
    increment!(:otp_attempts)
  end

  def otp_locked?
    otp_attempts >= MAX_OTP_ATTEMPTS
  end

  # ============================================================
  # ACTIONS
  # ============================================================
  def approve!(ip:)
    update!(
      status: :approved,
      decided_at: Time.current,
      ip_address: ip
    )
    sign_consent!
    cache_for_data_access!
    append_audit!("approved", ip: ip)
  end

  def approve_with_biometric!(ip:, liveness_session_id:, confidence:, face_similarity: nil, compared_against: nil)
    attrs = {
      status: :approved,
      decided_at: Time.current,
      ip_address: ip,
      liveness_session_id: liveness_session_id,
      liveness_confidence: confidence,
      biometric_verified_at: Time.current
    }

    # Store face comparison result in metadata for audit trail
    if face_similarity
      current_meta = self.metadata || {}
      current_meta["face_comparison"] = {
        "similarity" => face_similarity,
        "threshold" => FaceMatchService::SIMILARITY_THRESHOLD,
        "compared_against" => compared_against,
        "compared_at" => Time.current.iso8601
      }
      attrs[:metadata] = current_meta
    end

    update!(attrs)
    sign_consent!
    cache_for_data_access!
    append_audit!("approved_biometric", ip: ip, liveness_session_id: liveness_session_id,
                  confidence: confidence.to_f, face_similarity: face_similarity&.to_f)
  end

  def deny!(ip:)
    update!(
      status: :denied,
      decided_at: Time.current,
      ip_address: ip
    )
    append_audit!("denied", ip: ip)
  end

  # ============================================================
  # HMAC SIGNATURE (non-repudiation proof)
  # ============================================================
  def sign_consent!
    proof = consent_proof
    sig = partner.sign_payload(proof)
    update_columns(signature: sig)
  end

  def consent_proof
    {
      consent_token: consent_token,
      bonid: citizen.bonid,
      partner_id: partner_id,
      transaction_type: transaction_type,
      reference_id: reference_id,
      amount: amount&.to_s,
      currency: currency,
      status: status,
      decided_at: decided_at&.iso8601,
      scopes: scopes
    }
  end

  # ============================================================
  # SUMMARY (for API responses)
  # ============================================================
  # Face check is the only way to approve when the partner asked for
  # identity:verify (it paid for liveness proof) or the type is high-risk.
  # Declining never needs it.
  def face_check_required?
    Array(scopes).map(&:to_s).include?("identity:verify") ||
      FACE_CHECK_ONLY_TYPES.include?(transaction_type)
  end

  # Plain-language reason shown to the citizen ("To open or verify your
  # account"), by type group. Key under transaction_consents.purpose.*
  PURPOSE_GROUPS = {
    "account"  => %w[kyc_check lending_kyc account_opening loan_application balance_inquiry card_issuance],
    "money"    => MONEY_MOVEMENT_TYPES - CRYPTO_TYPES,
    "crypto"   => CRYPTO_TYPES,
    "medical"  => %w[medical_consultation pharmacy_check health_screening organ_donor_check blood_type_check],
    "consular" => %w[passport_renewal visa_processing consular_id diaspora_verify citizen_services]
  }.freeze

  # Government services each get their own reason (key = the type itself)
  GOVERNMENT_PURPOSE_TYPES = %w[civil_registry tax_service identity_issuance land_registry voter_status judicial_record].freeze

  def purpose_key
    return transaction_type if GOVERNMENT_PURPOSE_TYPES.include?(transaction_type)

    PURPOSE_GROUPS.find { |_, types| types.include?(transaction_type) }&.first || "default"
  end

  # Why the face check is required, for the citizen-facing explanation:
  # :identity_verify (partner asked for it), :wire_transfer or :crypto. Nil if not required.
  def face_check_reason
    return :identity_verify if Array(scopes).map(&:to_s).include?("identity:verify")
    return :wire_transfer if transaction_type == "wire_transfer"
    return :crypto if CRYPTO_TYPES.include?(transaction_type)
    nil
  end

  # How the citizen approved: "biometric" (live face check) or "otp"
  # (6-digit code). Nil until approved.
  def verification_method
    return nil unless approved?
    biometric_verified_at.present? ? "biometric" : "otp"
  end

  def summary
    {
      consent_token: consent_token,
      bonid: citizen.bonid,
      partner: partner.name,
      transaction_type: transaction_type,
      status: status,
      amount: amount&.to_s,
      currency: currency,
      reference_id: reference_id,
      signature: signature,
      verification_method: verification_method,
      decided_at: decided_at&.iso8601,
      expires_at: expires_at.iso8601,
      created_at: created_at.iso8601
    }
  end

  # ============================================================
  # AUDIT TRAIL
  # ============================================================
  def append_audit!(action, details = {})
    self.audit_log ||= {}
    self.audit_log[Time.current.iso8601] = {
      action: action,
      status: status,
      details: details,
      actor: Current.user&.id || "system"
    }
    save!(touch: false)
  end

  # ============================================================
  # TTL HELPER
  # ============================================================
  def ttl_for_type
    TTL_BY_TYPE[transaction_type] || DEFAULT_TTL
  end

  # ============================================================
  # DOUBLE-LOCK: DATA ACCESS CONTROL
  # ============================================================
  DEFAULT_DATA_ACCESS_WINDOW = 10.minutes

  # How long after approval the consent_token can pull identity data.
  # Configurable per-consent (set by partner plan or admin override).
  def data_access_window
    data_access_window_minutes.present? ? data_access_window_minutes.minutes : DEFAULT_DATA_ACCESS_WINDOW
  end

  # Can this consent still be used to access identity data?
  def data_access_allowed?
    return false unless approved?
    return false if decided_at.blank?
    return false if decided_at + data_access_window < Time.current
    return false if burn_after_read? && data_access_count > 0
    true
  end

  # Atomically claim the single read of a burn-after-read consent.
  # One SQL UPDATE that only succeeds while the count is still 0, so two
  # simultaneous requests can't both get the data. Returns true for the
  # request that wins, false for every other one.
  # Billing: true once this consent's data read has been charged.
  def billed?
    metadata.is_a?(Hash) && metadata["billed_at"].present?
  end

  # Atomically mark the consent as charged. True only for the one request
  # that wins, so parallel reads can't each be charged (or each skip it).
  def claim_billing!
    now = Time.current.iso8601
    claimed = self.class
      .where(id: id)
      .where("metadata->>'billed_at' IS NULL")
      .update_all([ "metadata = COALESCE(metadata, '{}'::jsonb) || jsonb_build_object('billed_at', ?::text)", now ]) == 1
    if claimed
      self.metadata = (metadata || {}).merge("billed_at" => now)
      clear_attribute_change(:metadata)
    end
    claimed
  end

  def claim_single_read!
    claimed = self.class
      .where(id: id, data_access_count: 0)
      .update_all([ "data_access_count = data_access_count + 1, data_accessed_at = ?", Time.current ]) == 1
    if claimed
      invalidate_cache!
      reload
    end
    claimed
  end

  # Record that identity data was accessed via this consent.
  # Called by background job (non-blocking). `counted: true` means the
  # read was already counted synchronously by claim_single_read!.
  def record_data_access!(ip:, scopes_used:, counted: false)
    unless counted
      increment!(:data_access_count)
      update_columns(data_accessed_at: Time.current)
    end
    append_audit!("data_accessed", ip: ip, scopes: scopes_used, access_number: data_access_count)
  end

  # Burn the consent (one-time use for highest security).
  def burned?
    burn_after_read? && data_access_count > 0
  end

  # Cache consent validation in Redis for fast lookups.
  # Called after approval — stores scopes + expiry for ~30min.
  def cache_for_data_access!
    return unless approved? && decided_at.present?

    cache_key = "consent:#{consent_token}:#{partner_id}"
    cache_data = {
      citizen_bonid: citizen.bonid,
      scopes: scopes,
      burn_after_read: burn_after_read?,
      data_access_count: data_access_count,
      expires_at: (decided_at + data_access_window).iso8601
    }
    Rails.cache.write(cache_key, cache_data, expires_in: data_access_window)
  end

  # Read cached consent data from Redis (returns nil on miss).
  def self.cached_consent(consent_token, partner_id)
    Rails.cache.read("consent:#{consent_token}:#{partner_id}")
  end

  # Invalidate cache (called after data access on burn_after_read).
  def invalidate_cache!
    Rails.cache.delete("consent:#{consent_token}:#{partner_id}")
  end

  private

  def generate_consent_token
    self.consent_token ||= SecureRandom.hex(16)
  end

  def set_expiry
    self.expires_at ||= ttl_for_type.from_now
    self.otp_expires_at ||= self.expires_at
  end

  # Backstop for the API check: no consent can be created for a BonID
  # whose identity isn't approved and unexpired right now.
  def citizen_identity_verified
    return if citizen.nil? || citizen.identity_currently_verified?
    errors.add(:citizen, "BonID is not currently verified")
  end

  # Backstop for the API check: only known scopes, and only ones the
  # partner's sector may request.
  def scopes_allowed_for_partner
    requested = Array(scopes).map(&:to_s)
    unknown = requested - CONSENT_SCOPES
    errors.add(:scopes, "unknown: #{unknown.join(', ')}") if unknown.any?
    return if partner.nil?

    not_allowed = requested - unknown - partner.allowed_consent_scopes
    errors.add(:scopes, "not allowed for this partner: #{not_allowed.join(', ')}") if not_allowed.any?
  end

  def crypto_currency?
    CRYPTO_CURRENCIES.include?(currency)
  end

  def normalize_currency
    self.currency = currency.to_s.strip.upcase.presence || "HTG"
  end

  def currency_allowed_for_type
    return if FIAT_CURRENCIES.include?(currency)

    if crypto_currency?
      return if CRYPTO_TYPES.include?(transaction_type)
      errors.add(:currency, "#{currency} is only allowed on crypto transaction types (#{CRYPTO_TYPES.join(', ')})")
    else
      allowed = FIAT_CURRENCIES + (CRYPTO_TYPES.include?(transaction_type) ? CRYPTO_CURRENCIES : [])
      errors.add(:currency, "#{currency.inspect} is not supported. Use one of: #{allowed.join(', ')}")
    end
  end

  def amount_precision_matches_currency
    return if amount.blank? || errors[:currency].any?

    max = crypto_currency? ? CRYPTO_DECIMALS : FIAT_DECIMALS
    decimals = amount.to_d.to_s("F").split(".", 2)[1].to_s.sub(/0+\z/, "").length
    errors.add(:amount, "has too many decimal places for #{currency} (max #{max})") if decimals > max
  end

  def apply_one_time_use_for_money
    self.burn_after_read = true if MONEY_MOVEMENT_TYPES.include?(transaction_type)
  end

  def expire_if_due
    self.status = :expired if pending? && expires_at.present? && expires_at < Time.current
  end
end
