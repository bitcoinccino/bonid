# frozen_string_literal: true

require "rails_helper"

# Reviewers approve and reject as themselves: real sign-in, Pundit, audit log,
# and always back to the reviewer's page
RSpec.describe "Reviewer decisions", type: :request do
  let(:reviewer) { create(:user, :verified).tap { |u| u.add_role(:reviewer) } }
  let(:submission) do
    create(:identity_submission, :pending).tap do |s|
      png = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
      s.signature.attach(io: StringIO.new(png), filename: "signature.png", content_type: "image/png")
    end
  end
  let(:page) { reviewers_identity_submission_path(submission) }

  before { sign_in reviewer, scope: :reviewer }

  def flag_duplicate!
    submission.update_column(:metadata, submission.metadata.merge("face_dedup" => { "duplicate" => true, "matched_user_id" => 42 }))
  end

  describe "approve" do
    it "approves as the reviewer, logs it and returns to the reviewer page" do
      patch reviewers_identity_submission_path(submission, approve: true)

      expect(response).to redirect_to(page)
      expect(submission.reload).to have_attributes(status: "approved", reviewer_id: reviewer.id)
      expect(submission.verified_at).to be_present
      expect(ReviewerActivity.where(user: reviewer, action: "approve", target: submission)).to exist
    end

    it "needs a signature" do
      submission.signature.purge
      patch reviewers_identity_submission_path(submission, approve: true)

      expect(submission.reload).to be_status_pending
      expect(flash[:alert]).to eq("Cannot approve submission without a signature.")
    end

    it "refuses a flagged submission without an override reason" do
      flag_duplicate!
      patch reviewers_identity_submission_path(submission, approve: true)

      expect(response).to redirect_to(page)
      expect(submission.reload).to be_status_pending
      expect(ReviewerActivity.where(action: "approve")).not_to exist
    end

    it "approves a flagged submission with an override, recorded twice for admins" do
      flag_duplicate!
      patch reviewers_identity_submission_path(submission, approve: true),
            params: { security_override: "true", override_reason: "verified_in_person" }

      expect(submission.reload).to be_status_approved
      expect(submission.metadata["security_override"]).to include(
        "approver_type" => "Reviewer", "approver_id" => reviewer.id, "override_reason" => "verified_in_person"
      )
      expect(ReviewerActivity.where(user: reviewer, action: "override_warning", target: submission)).to exist
    end
  end

  describe "reject" do
    it "rejects with a reason, as the reviewer" do
      patch reviewers_identity_submission_path(submission, reject: true),
            params: { identity_submission: { rejection_reason: "blurry_documents" } }

      expect(response).to redirect_to(page)
      expect(submission.reload).to have_attributes(status: "rejected", rejection_reason: "blurry_documents",
                                                   reviewer_id: reviewer.id)
      activity = ReviewerActivity.find_by(user: reviewer, action: "reject", target: submission)
      expect(activity.metadata).to include("rejection_reason" => "blurry_documents")
    end

    it "needs a known reason" do
      patch reviewers_identity_submission_path(submission, reject: true)
      expect(submission.reload).to be_status_pending

      patch reviewers_identity_submission_path(submission, reject: true),
            params: { identity_submission: { rejection_reason: "made_up" } }
      expect(submission.reload).to be_status_pending
      expect(flash[:alert]).to eq("Unknown rejection reason.")
    end
  end

  it "cannot reverse an approved BonID" do
    patch reviewers_identity_submission_path(submission, approve: true)
    patch reviewers_identity_submission_path(submission, reject: true),
          params: { identity_submission: { rejection_reason: "suspected_tampering" } }

    expect(submission.reload).to be_status_approved
    expect(flash[:alert]).to eq("Only pending submissions can be rejected.")
  end

  it "stages a submission in BonBin" do
    patch approve_bin_reviewers_identity_submission_path(submission)

    expect(response).to redirect_to(page)
    expect(submission.reload).to be_staged_for_bonbin
    expect(submission).to be_status_pending
  end

  it "has no reviewer route for admin-only actions" do
    post "/reviewers/identity_submissions/#{submission.id}/regenerate_qr"
    expect(response).to have_http_status(:not_found)
    expect(submission.reload.qr_png_base64).to be_nil
  end

  it "keeps admin-only buttons off the reviewer page" do
    get page

    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("Verify Signature", "Retry Face Match", %(action="/admin))
    expect(response.body).to include("Not verified yet")
  end
end
