# frozen_string_literal: true

require "rails_helper"

# Admin decisions go through SubmissionReview, the same rulebook as reviewers
RSpec.describe "Admin identity submission decisions", type: :request do
  let(:admin) { create(:admin_user) }
  let(:submission) do
    create(:identity_submission, :pending).tap do |s|
      png = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
      s.signature.attach(io: StringIO.new(png), filename: "signature.png", content_type: "image/png")
    end
  end
  let(:page) { admin_identity_submission_path(submission.uuid) }

  before do
    sign_in admin, scope: :admin_user
    allow_any_instance_of(Admin::ApplicationController).to receive(:ensure_guidelines_confirmed).and_return(true)
  end

  def flag_duplicate!
    submission.update_column(:metadata, submission.metadata.merge("face_dedup" => { "duplicate" => true }))
  end

  it "approves from the page's button with one approval email, recorded as the admin" do
    expect { patch admin_identity_submission_path(submission.uuid, approve: true) }
      .to have_enqueued_mail(UserMailer, :bonid_approved).exactly(:once)

    expect(response).to redirect_to(page)
    expect(submission.reload).to have_attributes(status: "approved", reviewed_by_admin_id: admin.id)
  end

  it "no longer lets the Approve button skip the fraud-flag override" do
    flag_duplicate!
    patch admin_identity_submission_path(submission.uuid, approve: true)

    expect(submission.reload).to be_status_pending
    expect(flash[:alert]).to include("security flags")
  end

  it "approves a flagged submission through the override modal" do
    flag_duplicate!
    patch admin_identity_submission_path(submission.uuid, approve: true),
          params: { security_override: "true", override_reason: "verified_in_person" }

    expect(submission.reload).to be_status_approved
    expect(submission.metadata.dig("security_override", "approver_type")).to eq("AdminUser")
  end

  it "rejects from the modal's scoped fields" do
    patch admin_identity_submission_path(submission.uuid, reject: true),
          params: { identity_submission: { rejection_reason: "expired_id", other_reason: "" } }

    expect(submission.reload).to have_attributes(status: "rejected", rejection_reason: "expired_id")
  end

  it "stages BadBin without emailing the citizen, then rejects it with one email" do
    expect {
      patch reject_bin_admin_identity_submission_path(submission.uuid),
            params: { identity_submission: { rejection_reason: "blurry_documents" } }
    }.not_to have_enqueued_mail(UserMailer, :bonid_rejected)

    expect(submission.reload).to be_staged_for_badbin
    expect(submission).to be_status_pending

    expect { post bulk_update_admin_identity_submissions_path, params: { bulk_action: "reject_bin" } }
      .to have_enqueued_mail(UserMailer, :bonid_rejected).exactly(:once)

    expect(submission.reload).to have_attributes(status: "rejected", rejection_reason: "blurry_documents")
    expect(submission).to be_staged_for_none
  end

  it "skips a flagged submission in a bulk BonBin approval" do
    flag_duplicate!
    patch approve_bin_admin_identity_submission_path(submission.uuid)
    post bulk_update_admin_identity_submissions_path, params: { bulk_action: "approve_bin", submission_ids: [ submission.uuid ] }

    expect(submission.reload).to be_status_pending
    expect(flash[:alert]).to include("security flags")
  end

  it "renders the BadBin modal with scoped fields" do
    get page

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(%(id="badBinModal"), %(name="identity_submission[rejection_reason]"))
  end
end
