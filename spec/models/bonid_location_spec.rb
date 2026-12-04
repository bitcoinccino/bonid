# frozen_string_literal: true

require "rails_helper"

# The BonID's 4th segment: department in Haiti, two-letter country abroad.
# Set at the first approved verification, kept when the citizen moves.
RSpec.describe "BonID location segment" do
  describe CountryCode do
    it "turns names in any language into two-letter codes" do
      expect([ "United States", "États-Unis", "us", "Canada", "Dominican Republic", "Haïti" ].map { described_class.normalize(_1) })
        .to eq(%w[US US US CA DO HT])
      expect([ "OTHER", "", nil ].map { described_class.normalize(_1) }).to eq([ nil, nil, nil ])
    end
  end

  describe IdentitySubmission, "country_of_residence" do
    it "is saved as the two-letter code" do
      submission = build(:identity_submission, country_of_residence: "United States")
      submission.valid?
      expect(submission.country_of_residence).to eq("US")
    end

    it "refuses a country it can't identify instead of saving OTHER" do
      submission = build(:identity_submission, country_of_residence: "OTHER")
      expect(submission).not_to be_valid
      expect(submission.errors[:country_of_residence]).to be_present
    end
  end

  describe User do
    let(:citizen) { create(:user, :with_address, first_name: "Geralde", last_name: "Joseph", dob: Date.new(1994, 9, 24), sex: "female") }

    def us_submission
      build(:identity_submission, :pending, user: citizen, country_of_residence: "US", host_country_id_type: "drivers_license", bonid: nil).tap do |s|
        s.host_country_id.attach(io: StringIO.new("x"), filename: "license.png", content_type: "image/png")
        s.save!
      end
    end

    def move_to_us!
      citizen.address.update!(country: "United States", street_address: "1 Main St", city: "Miramar", state: "FL", postal_code: "33025")
    end

    it "uses the country code abroad" do
      move_to_us!
      expect(citizen.reload.generate_bonid!.split("-")[3]).to eq("US")
    end

    it "fixes the location at first approval if they moved after the profile BonID was made" do
      citizen.generate_bonid!
      before = citizen.reload.bonid
      expect(before.split("-")[3]).not_to eq("US")

      move_to_us!
      us_submission.mark_as_verified!

      citizen.reload
      expect(citizen.bonid.split("-")[3]).to eq("US")
      expect(BonidAlias.resolve(before)).to eq(citizen.bonid) # old code still resolves
    end

    it "keeps the location after the first approval, even after a move" do
      citizen.generate_bonid!
      create(:identity_submission, :pending, user: citizen, bonid: nil).mark_as_verified!
      issued = citizen.reload.bonid

      # Moved to the US afterwards; a later rebuild (e.g. name change) keeps it
      move_to_us!
      citizen.identity_submissions.update_all(country_of_residence: "US")
      expect(citizen.reload.bonid_location_code).to eq("US")
      expect(citizen.generate_bonid!.split("-")[3]).to eq(issued.split("-")[3])
    end
  end
end
