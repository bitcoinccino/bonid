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

RSpec.describe "Masked identifiers once locked", type: :request do
  let!(:citizen) do
    create(:user, :profile_complete, is_diaspora: false, preferred_locale: "fr",
           id_number: "K7M3P2Q41", ninu: "0987654321", phone: "+50937123456")
  end

  before { sign_in citizen, scope: :citizen }

  it "shows only the last 4 of the NINU, card number and phone after submission" do
    create(:identity_submission, :pending, user: citizen)
    get edit_citizens_profile_path

    body = response.body
    expect(body).not_to include("0987654321")
    expect(body).not_to include("K7M3P2Q41")
    expect(body).not_to include("37123456")
    expect(body).to include("••••••4321")
    expect(body).to include("•••••2Q41")
  end

  it "shows them in full while the profile is still editable" do
    get edit_citizens_profile_path
    expect(response.body).to include("0987654321")
    expect(response.body).to include("K7M3P2Q41")
  end
end
