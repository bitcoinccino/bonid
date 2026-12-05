# frozen_string_literal: true

require "rails_helper"

# Revoking a partner from the citizen dashboard must send exactly one
# consent.revoked webhook. The controller used to queue its own on top of the
# one ConsentGrant#revoke! queues, so partners received every revocation twice.
RSpec.describe "Citizen revokes partner access", type: :request do
  include ActiveJob::TestHelper

  let!(:citizen) { create(:user, is_diaspora: false) }
  let(:partner) { create(:partner, :approved, webhook_url: "https://example.com/webhook", webhook_secret: SecureRandom.hex(16)) }
  let!(:grant) do
    ConsentGrant.create!(
      citizen: citizen, partner: partner,
      requested_scopes: %w[openid profile], granted_scopes: %w[openid profile],
      status: :approved, granted_at: Time.current, expires_at: 90.days.from_now
    )
  end

  before { sign_in citizen, scope: :citizen }

  it "queues one consent.revoked webhook and revokes the partner's tokens" do
    token = OauthAccessToken.create!(partner: partner, citizen: citizen, scopes: %w[openid], expires_at: 1.hour.from_now)

    delete citizens_consent_path(grant), as: :turbo_stream

    webhooks = enqueued_jobs.select { |j| j["job_class"] == "ConsentWebhookJob" }
    expect(webhooks.map { |j| j["arguments"] }).to eq([ [ grant.id, "consent.revoked" ] ])
    expect(grant.reload).to be_revoked
    expect(token.reload.revoked_at).to be_present
  end
end
