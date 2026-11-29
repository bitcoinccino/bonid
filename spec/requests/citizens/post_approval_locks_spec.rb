# frozen_string_literal: true

require "rails_helper"

# After approval a BonID's verified data can't be changed by editing:
# the photo partners recognize the citizen by, the ID details, the
# address, the phone, and the approved submission itself.
RSpec.describe "Post-approval locks", type: :request do
  let!(:citizen) { create(:user, :profile_complete, is_diaspora: false, preferred_locale: "fr") }
  let!(:submission) { create(:identity_submission, :approved, user: citizen) }

  before { sign_in citizen, scope: :citizen }

  describe "profile update" do
    it "keeps photo, phone, ID details, birth place and address; saves the rest" do
      original = citizen.reload.attributes.slice("phone", "id_number", "id_type", "ninu", "birth_commune_id")
      original_photo = citizen.photo.attached? ? citizen.photo.blob.id : nil

      patch citizens_profile_path, params: {
        user: {
          photo: Rack::Test::UploadedFile.new(Rails.root.join("spec/fixtures/files/selfie.png"), "image/png"),
          phone: "37000000",
          id_number: "999999999999",
          ninu: "1234567890",
          birth_commune_id: 0,
          address_attributes: { street_address: "New street 99" },
          marital_status: "married",
          prefix: User::PREFIXES.first
        }
      }

      citizen.reload
      expect(citizen.attributes.slice(*original.keys)).to eq(original)
      expect(citizen.photo.attached? ? citizen.photo.blob.id : nil).to eq(original_photo)
      expect(citizen.address&.street_address).not_to eq("New street 99")
      expect(citizen.marital_status).to eq("married")
      expect(citizen.prefix).to eq(User::PREFIXES.first)
    end

    it "shows the ID and address steps as locked" do
      get edit_citizens_profile_path

      body = response.body
      expect(body).to include(CGI.escapeHTML(I18n.t("citizen_portal.profile.id.locked_notice", locale: :fr)))
      expect(body.scan(/<fieldset class="pf-locked" disabled>/).size).to eq(2)
      expect(body).to match(/id="citizen_phone"[^>]*disabled/m)
    end
  end

  describe "identity submission update" do
    it "refuses to change an approved submission" do
      patch citizens_identity_submission_path(public_token: submission.public_token),
            params: { identity_submission: { document_number: "999999999999" } }

      expect(response).to redirect_to(citizens_identity_submission_path(public_token: submission.public_token))
      expect(submission.reload).to be_status_approved
    end
  end

  describe "model guard" do
    it "won't save new document details on an approved submission" do
      submission.document_number = "999999999999"

      expect(submission.save).to be(false)
      expect(submission.errors.details[:document_number]).to include(a_hash_including(error: :locked_after_approval))
    end

    it "still lets status changes through" do
      expect(submission.update(status: :revoked)).to be(true)
    end
  end
end

# One photo: the liveness selfie. The profile never takes an upload, and
# approval fails rather than leave the citizen without the selfie as photo.
RSpec.describe "Single verified photo", type: :request do
  let!(:citizen) { create(:user, :profile_complete, is_diaspora: false, preferred_locale: "fr") }

  before { sign_in citizen, scope: :citizen }

  it "has no photo step and ignores an uploaded photo, verified or not" do
    get edit_citizens_profile_path
    expect(response.body).not_to include('name="user[photo]"')

    citizen.photo.purge if citizen.photo.attached?
    patch citizens_profile_path, params: {
      user: { photo: Rack::Test::UploadedFile.new(Rails.root.join("spec/fixtures/files/selfie.png"), "image/png") }
    }
    expect(citizen.reload.photo).not_to be_attached
  end

  it "counts the profile complete without a photo" do
    citizen.photo.purge if citizen.photo.attached?
    expect(citizen.reload).to be_profile_complete
  end

  it "makes the approved selfie the citizen's photo" do
    submission = create(:identity_submission, user: citizen)
    submission.update!(status: :approved)

    expect(citizen.reload.photo.blob).to eq(submission.selfie.blob)
  end

  it "won't approve a submission without a selfie" do
    submission = create(:identity_submission, user: citizen)
    submission.selfie.purge

    expect(submission.reload.update(status: :approved)).to be(false)
    expect(submission.errors[:selfie]).to be_present
  end

  it "rolls the approval back if the selfie can't become the photo" do
    submission = create(:identity_submission, user: citizen)
    allow_any_instance_of(IdentitySubmission).to receive(:copy_selfie_to_user_photo).and_raise("storage down")

    expect { submission.update!(status: :approved) }.to raise_error("storage down")
    expect(submission.reload).to be_status_pending
  end
end
