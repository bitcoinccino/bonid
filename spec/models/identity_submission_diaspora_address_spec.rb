# frozen_string_literal: true

require "rails_helper"

# Living abroad: a Driver's License / State ID can also count as proof of
# address, but only when the citizen confirms its address is current.
RSpec.describe IdentitySubmission, "diaspora proof of address" do
  let(:png) { Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==") }

  def diaspora_submission(host_type: "drivers_license", covers: nil)
    build(:identity_submission, country_of_residence: "US", host_country_id_type: host_type).tap do |s|
      s.diaspora_proof_of_address = nil # the factory adds a bill; these start without one
      s.host_country_id.attach(io: StringIO.new(png), filename: "license.png", content_type: "image/png")
      s.host_id_covers_address = covers unless covers.nil?
    end
  end

  it "needs a separate proof by default (box left unchecked)" do
    submission = diaspora_submission

    expect(submission).not_to be_valid
    expect(submission.errors[:diaspora_proof_of_address]).to be_present
  end

  it "accepts the license as proof once the citizen confirms the address" do
    submission = diaspora_submission(covers: "1")

    expect(submission.host_id_covers_address?).to be true
    submission.valid?
    expect(submission.errors[:diaspora_proof_of_address]).to be_empty
  end

  it "accepts a bill or lease instead" do
    submission = diaspora_submission(covers: "0")
    submission.diaspora_proof_of_address.attach(io: StringIO.new(png), filename: "bill.png", content_type: "image/png")

    submission.valid?
    expect(submission.errors[:diaspora_proof_of_address]).to be_empty
  end

  it "ignores the box for IDs that don't print a home address" do
    submission = diaspora_submission(host_type: "green_card", covers: "1")

    expect(submission.host_id_covers_address?).to be false
    expect(submission).not_to be_valid
    expect(submission.errors[:diaspora_proof_of_address]).to be_present
  end

  it "keeps the rest of the metadata when the box is set" do
    submission = diaspora_submission(covers: "1")

    expect(submission.metadata).to include("liveness" => { "reused" => true }, "host_id_covers_address" => true)
  end

  it "doesn't touch residents of Haiti" do
    submission = build(:identity_submission, country_of_residence: "HT")

    submission.valid?
    expect(submission.errors[:diaspora_proof_of_address]).to be_empty
  end

  describe "connection to Haiti" do
    it "is required when living abroad, and stored with the rest of the metadata" do
      submission = diaspora_submission(covers: "1")
      submission.diaspora_connection = ""
      expect(submission).not_to be_valid
      expect(submission.errors[:diaspora_connection]).to be_present

      submission.diaspora_connection = "dual_citizen"
      submission.valid?
      expect(submission.errors[:diaspora_connection]).to be_empty
      expect(submission.metadata).to include("diaspora_connection" => "dual_citizen", "host_id_covers_address" => true)
    end

    it "isn't asked of residents of Haiti" do
      submission = build(:identity_submission, country_of_residence: "HT")
      submission.valid?
      expect(submission.errors[:diaspora_connection]).to be_empty
    end
  end
end
