# frozen_string_literal: true

require "rails_helper"

# Allow on a pending partner request (consents page card, and where the
# request email's "Review request" button leads).
RSpec.describe "Citizen approves a pending consent request", type: :request do
  let(:partner) { create(:partner, name: "Zellus") }
  let(:citizen) { create(:user, :with_address, :identity_verified, preferred_locale: "en") }
  let!(:grant)  { create(:consent_grant, citizen: citizen, partner: partner, requested_scopes: %w[profile email], status: :pending) }

  it "grants exactly the requested scopes" do
    sign_in citizen, scope: :citizen
    expect { patch approve_citizens_consent_path(grant) }
      .to have_enqueued_job(ConsentWebhookJob).with(grant.id, "consent.approved")

    expect(response).to redirect_to(citizens_consents_path)
    grant.reload
    expect(grant).to be_approved
    expect(grant.granted_scopes).to eq(%w[profile email])
  end

  it "can't approve another citizen's request" do
    sign_in create(:user, :verified), scope: :citizen
    patch approve_citizens_consent_path(grant)
    expect(grant.reload).to be_pending
  end

  it "requires sign-in" do
    patch approve_citizens_consent_path(grant)
    expect(grant.reload).to be_pending
  end

  it "the card's Allow form targets the approve route" do
    sign_in citizen, scope: :citizen
    get citizens_consents_path
    expect(response.body).to include(approve_citizens_consent_path(grant))
  end
end
