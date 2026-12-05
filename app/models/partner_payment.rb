# frozen_string_literal: true

class PartnerPayment < ApplicationRecord
  # ============================================================
  # ASSOCIATIONS
  # ============================================================
  belongs_to :partner
  has_one :invoice, dependent: :restrict_with_exception

  # ============================================================
  # ENUMS (string-backed for clarity)
  # ============================================================
  STATUSES       = %w[pending completed failed refunded].freeze
  PAYMENT_TYPES  = %w[top_up].freeze
  PAYMENT_METHODS = %w[moncash stripe].freeze

  # USDC through Stripe Checkout (Stripe's stablecoin payments). Off until
  # STRIPE_STABLECOIN_ENABLED=true and Stablecoins is on in the Stripe
  # Dashboard. Recorded as payment_method "stripe" + metadata rail
  # "stablecoin", so the webhook and fulfillment stay the same.
  def self.stablecoin_enabled?
    ActiveModel::Type::Boolean.new.cast(ENV.fetch("STRIPE_STABLECOIN_ENABLED", false))
  end

  # What the partner paid with: "stablecoin", "stripe" (card) or "moncash"
  def method_key
    stablecoin? ? "stablecoin" : payment_method
  end

  def stablecoin?
    payment_method == "stripe" && metadata.is_a?(Hash) && metadata["rail"] == "stablecoin"
  end

  validates :status, inclusion: { in: STATUSES }
  validates :payment_type, inclusion: { in: PAYMENT_TYPES }
  validates :payment_method, inclusion: { in: PAYMENT_METHODS }
  validates :order_id, presence: true, uniqueness: true
  validates :amount, presence: true, numericality: { greater_than: 0 }
  validates :currency, presence: true

  # ============================================================
  # SCOPES
  # ============================================================
  scope :recent,      -> { order(created_at: :desc) }
  scope :successful,  -> { where(status: "completed") }
  scope :pending,     -> { where(status: "pending") }
  scope :failed,      -> { where(status: "failed") }
  scope :for_partner, ->(partner) { where(partner: partner) }
  scope :moncash,     -> { where(payment_method: "moncash") }
  scope :stripe,      -> { where(payment_method: "stripe") }
  scope :top_ups, -> { where(payment_type: "top_up") }

  # ============================================================
  # CALLBACKS
  # ============================================================
  before_validation :generate_order_id, on: :create, if: -> { order_id.blank? }

  # ============================================================
  # INSTANCE METHODS
  # ============================================================
  def completed?
    status == "completed"
  end

  def pending?
    status == "pending"
  end

  def failed?
    status == "failed"
  end

  def complete!(transaction_id: nil)
    update!(
      status: "completed",
      transaction_id: transaction_id,
      paid_at: Time.current
    )
  end

  def fail!(reason: nil)
    update!(
      status: "failed",
      failure_reason: reason
    )
  end

  def formatted_amount
    if currency == "HTG"
      "#{amount.to_i.to_s.reverse.gsub(/(\d{3})(?=\d)/, '\\1,').reverse} HTG"
    else
      # "$100.00", "$1,000.00" (was "$100.0")
      "$#{ActiveSupport::NumberHelper.number_to_delimited(format('%.2f', amount.to_d))}"
    end
  end

  # The first 8 hex characters of the order number (BONID-73AF3971BFAFD3AF-20261204
  # -> 73AF3971), short enough to stay on one line on mobile Checkout. The full
  # order_id stays in Stripe metadata and on the invoice PDF.
  def short_reference
    order_id.to_s.split("-")[1].to_s[0, 8].presence || order_id.to_s
  end

  private

  def generate_order_id
    self.order_id = "BONID-#{SecureRandom.hex(8).upcase}-#{Time.current.strftime('%Y%m%d')}"
  end
end
