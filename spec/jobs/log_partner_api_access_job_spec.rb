# frozen_string_literal: true

require "rails_helper"

RSpec.describe LogPartnerApiAccessJob do
  let(:partner) { create(:partner) }
  let(:base) do
    { partner_id: partner.id, endpoint: "/api/v1/identity/DL-1988-M-OU-P8697XDS", request_method: "GET",
      status_code: 200, response_time_ms: 12.3, ip_address: "1.1.1.1", user_agent: "test",
      requested_at: Time.current.iso8601 }
  end

  it "stores the BonID and credits charged for the Verifications history" do
    described_class.perform_now(**base, bonid: "DL-1988-M-OU-P8697XDS", credits_charged: 0.49)

    expect(PartnerApiLog.last).to have_attributes(bonid: "DL-1988-M-OU-P8697XDS", credits_charged: BigDecimal("0.49"))
  end

  it "still works for jobs enqueued without them" do
    expect { described_class.perform_now(**base) }.to change(PartnerApiLog, :count).by(1)
  end
end
