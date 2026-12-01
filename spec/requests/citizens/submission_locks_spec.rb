# frozen_string_literal: true

require "rails_helper"

# Locked from submission, not only from approval: while a verification is
# pending, neither the profile's verified fields nor the submission change.
# A rejection unlocks both for a correction.
RSpec.describe "Locks from submission onward", type: :request do
  let!(:citizen) { create(:user, :profile_complete, is_diaspora: false, preferred_locale: "fr") }

  before { sign_in citizen, scope: :citizen }

  context "while a verification is pending" do
    let!(:submission) { create(:identity_submission, :pending, user: citizen) }

    it "keeps the ID details and phone, saves the rest" do
      original = citizen.reload.attributes.slice("phone", "id_number", "ninu")

      patch citizens_profile_path, params: {
        user: { phone: "37000000", id_number: "Z99999999", ninu: "1234567890", marital_status: "married" }
      }

      citizen.reload
      expect(citizen.attributes.slice(*original.keys)).to eq(original)
      expect(citizen.marital_status).to eq("married")
    end

    it "won't open the submission for editing" do
      get edit_citizens_identity_submission_path(public_token: submission.public_token)
      expect(response).to redirect_to(citizens_identity_submission_path(public_token: submission.public_token))
    end
  end

  context "after a rejection" do
    let!(:submission) { create(:identity_submission, :pending, user: citizen) }

    before { submission.update_columns(status: IdentitySubmission.statuses[:rejected]) }

    it "sends a correction through the resubmission flow" do
      get edit_citizens_identity_submission_path(public_token: submission.public_token)
      expect(response).to redirect_to(new_citizens_identity_submission_path(resubmission_from: submission.public_token))
    end

    it "lets the citizen correct their ID details" do
      patch citizens_profile_path, params: { user: { id_number: "Z99999999" } }
      expect(citizen.reload.id_number).to eq("Z99999999")
    end
  end
end
