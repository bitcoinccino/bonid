# frozen_string_literal: true

require "rails_helper"

RSpec.describe IdentitySubmission, "NINU and document number rules", type: :model do
  it "requires a NINU on a new CIN submission" do
    submission = build(:identity_submission, ninu: nil)
    expect(submission).not_to be_valid
    expect(submission.errors[:ninu]).to include(I18n.t("alerts.validation.user.ninu_required"))
  end

  it "accepts a passport submission without a NINU" do
    submission = build(:identity_submission, id_type: :passport, document_number: "R10772334", ninu: nil)
    submission.valid?
    expect(submission.errors[:ninu]).to be_empty
  end

  it "still refuses a malformed NINU on a passport submission" do
    submission = build(:identity_submission, id_type: :passport, document_number: "R10772334", ninu: "12345")
    submission.valid?
    expect(submission.errors[:ninu]).to include(I18n.t("alerts.validation.user.ninu_format"))
  end

  it "stores the NINU encrypted with a keyed digest" do
    submission = create(:identity_submission, ninu: "012-345-6789")
    expect(submission.reload.ninu).to eq("0123456789")
    expect(submission.ninu_digest).to eq(described_class.ninu_digest_for("0123456789"))
    expect(submission.ninu_digest).not_to include("0123456789")
  end

  it "refuses a NINU already held by another person" do
    create(:identity_submission, ninu: "0123456789")
    other = build(:identity_submission, ninu: "0123456789")
    expect(other).not_to be_valid
    expect(other.errors[:ninu]).to include(I18n.t("alerts.validation.identity.ninu_taken"))
  end

  it "lets the same person come back with the same NINU and a new card" do
    first = create(:identity_submission, ninu: "0123456789", status: :rejected)
    renewal = build(:identity_submission, user: first.user, ninu: "0123456789", document_number: "N3WCARD01")
    expect(renewal).to be_valid
  end

  it "ignores rejected submissions from someone else" do
    create(:identity_submission, ninu: "0123456789", status: :rejected)
    expect(build(:identity_submission, ninu: "0123456789")).to be_valid
  end

  it "refuses a card number another person already uses" do
    create(:identity_submission, document_number: "T1K2N8697")
    other = build(:identity_submission, document_number: "T1K2N8697")
    expect(other).not_to be_valid
    expect(other.errors[:document_number]).to include(I18n.t("alerts.validation.identity.document_taken"))
  end

  it "doesn't require a NINU to revoke an older approved submission without one" do
    submission = create(:identity_submission, :approved)
    submission.update_columns(ninu: nil, ninu_digest: nil)
    expect(submission.reload.update(status: :revoked)).to be(true)
  end
end

RSpec.describe IdentitySubmission, "issuer", type: :model do
  it "fills the issuer from the type on a new submission" do
    expect(create(:identity_submission, id_type: :cin).document_issuer).to eq(DocumentIssuers.for(:cin))
  end
end
