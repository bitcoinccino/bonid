# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApiHealth, "#recent_errors" do
  let(:partner) { create(:partner, :approved) }

  def log!(status, at)
    PartnerApiLog.create!(partner: partner, status_code: status, request_method: "POST",
                          endpoint: "/api/v1/transaction_consents", requested_at: at)
  end

  it "lists only errors from the last 7 days, like the error rate" do
    log!(404, 2.days.ago)
    log!(500, 30.days.ago)
    log!(200, 1.day.ago)

    expect(described_class.new(partner).recent_errors.map { |e| e[:status] }).to eq([ 404 ])
  end
end
