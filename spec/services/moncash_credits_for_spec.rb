# frozen_string_literal: true

require "rails_helper"

# What a paid MonCash order adds to the wallet (1 credit = $1.00).
RSpec.describe MoncashPaymentService, "#credits_for" do
  let(:partner) { create(:partner) }
  let(:service) { described_class.allocate } # no MonCash credentials needed

  def order(amount_htg:, metadata:, credits: nil)
    partner.partner_payments.create!(payment_method: "moncash", order_id: "ORD-#{SecureRandom.hex(4)}", amount: amount_htg,
                                     currency: "HTG", status: "pending", payment_type: "top_up", credits: credits, metadata: metadata)
  end

  it "credits $100 for an old $100 order that stored 10,000 old-unit credits" do
    payment = order(amount_htg: 13833.75, metadata: { credits: 10000, usd_amount: 100.0, exchange_rate: "138.3375" })

    expect(service.credits_for(payment)).to eq(BigDecimal("100"))
  end

  it "credits the dollars chosen on a current order" do
    payment = order(amount_htg: 6916.88, metadata: { credits: 50, usd_amount: 50, exchange_rate: "138.3375" })

    expect(service.credits_for(payment)).to eq(BigDecimal("50"))
  end

  it "never credits more than was actually paid in HTG" do
    payment = order(amount_htg: 6916.88, metadata: { usd_amount: 500, exchange_rate: "138.3375" }) # paid for $50

    expect(service.credits_for(payment)).to eq(BigDecimal("50"))
  end

  it "ignores an inflated credits column too" do
    payment = order(amount_htg: 13833.75, credits: 10000, metadata: { exchange_rate: "138.3375" })

    expect(service.credits_for(payment)).to eq(BigDecimal("100"))
  end
end
