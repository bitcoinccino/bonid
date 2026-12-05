# frozen_string_literal: true

require "rails_helper"

# Card top-ups: a paid Checkout Session credits the wallet exactly once.
RSpec.describe StripeTopUpFulfillment do
  include ActiveJob::TestHelper

  let(:partner) { create(:partner, credit_balance: 10) }
  let!(:payment) do
    partner.partner_payments.create!(payment_method: "stripe", amount: 50, currency: "USD", status: "pending",
                                     payment_type: "top_up", stripe_session_id: "cs_test_123",
                                     metadata: { credits: 50, usd_amount: 50 })
  end

  def session(**overrides)
    Stripe::Checkout::Session.construct_from({
      id: "cs_test_123", object: "checkout.session", payment_status: "paid", currency: "usd",
      amount_total: 5000, client_reference_id: payment.id.to_s, payment_intent: "pi_123",
      metadata: { payment_id: payment.id, partner_id: partner.id, type: "credit_top_up" }
    }.merge(overrides))
  end

  def receipts = enqueued_jobs.count { |j| j["arguments"]&.first == "Partners::BillingMailer" }

  it "credits what Stripe charged, completes the order, and sends one receipt" do
    Rails.cache.clear
    CurrencyRate.create!(rate: 138.3375, effective_rate: 138.3375)
    result = described_class.call(session)

    expect(result.status).to eq(:fulfilled)
    expect(partner.reload.credit_balance).to eq(BigDecimal("60"))
    expect(payment.reload).to have_attributes(status: "completed", credits: BigDecimal("50"), transaction_id: "pi_123")
    expect(payment.metadata["exchange_rate"]).to eq(CurrencyRate.current.effective_rate.to_s) # frozen at confirmation for the invoice
    expect(partner.credit_ledger_entries.where(entry_type: "top_up", transaction_id: "cs_test_123").count).to eq(1)
    expect(receipts).to eq(1)
  end

  it "never credits twice for the same session (webhook retries, return page)" do
    3.times { described_class.call(session) }

    expect(partner.reload.credit_balance).to eq(BigDecimal("60"))
    expect(receipts).to eq(1)
  end

  it "refuses a second ledger credit for the same session at the database level" do
    partner.top_up_credits!(amount: 50, payment_method: "stripe", transaction_id: "cs_test_123")

    expect { partner.top_up_credits!(amount: 50, payment_method: "stripe", transaction_id: "cs_test_123") }
      .to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "uses Stripe's amount, not the amount the order was created with" do
    described_class.call(session(amount_total: 2500)) # Stripe charged $25

    expect(partner.reload.credit_balance).to eq(BigDecimal("35"))
  end

  it "credits nothing for an unpaid session" do
    result = described_class.call(session(payment_status: "unpaid"))

    expect(result.status).to eq(:not_paid)
    expect(partner.reload.credit_balance).to eq(BigDecimal("10"))
    expect(payment.reload).to be_pending
  end

  it "won't credit an order that belongs to a different session" do
    result = described_class.call(session(id: "cs_other"))

    expect(result.status).to eq(:unknown_session)
    expect(partner.reload.credit_balance).to eq(BigDecimal("10"))
  end

  it "marks the order failed when the session expires" do
    described_class.fail!(session, reason: "checkout.session.expired")

    expect(payment.reload).to have_attributes(status: "failed", failure_reason: "checkout.session.expired")
  end
end
