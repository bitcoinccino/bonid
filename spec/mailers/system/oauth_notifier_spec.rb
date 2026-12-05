# frozen_string_literal: true

require "rails_helper"

RSpec.describe System::OauthNotifier, type: :mailer do
  describe "#consent_approved (to the partner)" do
    let(:partner) { create(:partner, name: "Zellus", email: "ops@partner.example") }
    let(:citizen) { create(:user, :verified, first_name: "Jean", last_name: "Louis") }
    let(:grant) do
      create(:consent_grant, :approved, citizen: citizen, partner: partner,
                                        requested_scopes: %w[openid profile email],
                                        granted_scopes: %w[openid profile email])
    end
    let(:mail) { described_class.consent_approved(grant) }
    let(:body) { mail.body.encoded }

    it "is addressed to the partner, names the citizen by masked BonID only, and lists what was shared" do
      masked = ApplicationController.helpers.mask_bonid(citizen.bonid)
      expect(mail.to).to eq([ "ops@partner.example" ])
      expect(mail.subject).to eq("Access granted: BonID #{masked}")
      expect(body).to include(masked, "A citizen gave Zellus access")
      expect(mail.subject + body).not_to include("Jean", "Louis", "Your consent for")
      expect(body).not_to include("openid")
    end
  end

  describe "#consent_revoked (to the partner)" do
    let(:partner) { create(:partner, name: "Zellus", email: "ops@partner.example") }
    let(:citizen) { create(:user, :verified, first_name: "Jean", last_name: "Louis") }
    let(:grant) do
      create(:consent_grant, :approved, citizen: citizen, partner: partner).tap do |g|
        g.update!(status: :revoked, revoked_at: Time.zone.parse("2026-12-01 10:00"))
      end
    end
    let(:mail) { described_class.consent_revoked(grant) }
    let(:body) { mail.body.encoded }

    it "is addressed to the partner and names the citizen by masked BonID only" do
      masked = ApplicationController.helpers.mask_bonid(citizen.bonid)
      expect(mail.to).to eq([ "ops@partner.example" ])
      expect(mail.subject).to eq("Access removed: BonID #{masked}")
      expect(body).to include(masked, "Zellus")
      expect(mail.subject + body).not_to include("Jean", "Louis")
    end

    it "states the 30-day deletion deadline with the legal-retention exception" do
      expect(body).to include("December 31, 2026", "except records you are legally required to retain")
      expect(body).not_to include("You have revoked consent")
    end
  end
end
