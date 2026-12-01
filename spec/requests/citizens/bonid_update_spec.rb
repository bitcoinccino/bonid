# frozen_string_literal: true

require "rails_helper"

# "Valid until replaced": a renewal or name change never suspends the
# current BonID. It stays approved (partners see update_pending) until the
# update itself is approved, which supersedes it. Suspension stays for
# fraud / officer revocation only.
RSpec.describe "BonID update (renewal / name change) keeps the BonID valid", type: :request do
  let!(:citizen)  { create(:user, :profile_complete, :verified, preferred_locale: "fr") }
  let!(:approved) { citizen.identity_submissions.status_approved.first }

  before { sign_in citizen, scope: :citizen }

  def file_update(reason: "expired")
    create(:identity_submission, :pending, user: citizen, submission_type: :reissue, reason: reason,
           ninu: citizen.identity_submissions.first.ninu, document_number: "N3WCARD01")
  end

  describe "starting an update" do
    it "name change: leaves the BonID approved and opens the form (abandoning it changes nothing)" do
      post request_new_citizens_identity_submissions_path, params: { reason: "name_change" }

      expect(response).to redirect_to(new_citizens_identity_submission_path(resubmission_from: approved.public_token, reason: "name_change"))
      expect(approved.reload).to be_status_approved
      expect(citizen.reload.pending_identity_update).to be_nil
    end

    it "the form for an update of an approved BonID posts a renewal with its reason" do
      get new_citizens_identity_submission_path(resubmission_from: approved.public_token, reason: "name_change")

      expect(response).to have_http_status(:ok)
      expect(response.body).to match(/<input[^>]*value="reissue"[^>]*name="identity_submission\[submission_type\]"|<input[^>]*name="identity_submission\[submission_type\]"[^>]*value="reissue"/)
      expect(response.body).to match(/<input[^>]*value="name_change"[^>]*name="identity_submission\[reason\]"|<input[^>]*name="identity_submission\[reason\]"[^>]*value="name_change"/)
    end

    it "expired card: sends the citizen to the full form for the new card, BonID untouched" do
      approved.update_columns(document_expiry_date: 1.day.ago.to_date)
      post request_new_citizens_identity_submissions_path, params: { reason: "expired" }

      expect(response).to redirect_to(new_citizens_identity_submission_path(resubmission_from: approved.public_token, reason: "expired"))
      expect(approved.reload).to be_status_approved
      expect(citizen.reload.pending_identity_update).to be_nil
    end

    it "expired: files the renewal and keeps the current BonID approved" do
      approved.update_columns(document_expiry_date: 2.years.from_now.to_date)
      post request_new_citizens_identity_submissions_path, params: { reason: "expired" }

      expect(approved.reload).to be_status_approved
      expect(citizen.reload.pending_identity_update).to include(type: "renewal")
    end
  end

  describe "while the update is under review" do
    before { file_update(reason: "name_change") }

    it "keeps reporting the approved BonID" do
      citizen.reload
      expect(citizen.verified_identity_submission).to eq(approved)
      expect(citizen.bonid_profile[:verification_status]).to eq("approved")
      expect(citizen.pending_identity_update).to include(type: "name_change")
    end

    it "tells the citizen on the dashboard that the BonID stays valid" do
      get citizens_dashboard_path
      expect(response.body).to include(I18n.t("citizen_portal.update.in_progress_name_change", locale: :fr).then { CGI.escapeHTML(_1) })
    end

    it "refuses a second update" do
      second = build(:identity_submission, :pending, user: citizen, submission_type: :reissue, reason: "expired")
      expect(second).not_to be_valid
      expect(second.errors[:base]).to include(I18n.t("alerts.validation.identity.update_in_progress"))
    end

    it "keeps the identity fields locked" do
      patch citizens_profile_path, params: { user: { id_number: "Z99999999" } }
      expect(citizen.reload.id_number).not_to eq("Z99999999")
    end
  end

  describe "approving the update" do
    it "supersedes the old BonID (revoked as superseded, not suspended)" do
      update = file_update
      update.update!(status: :approved, verified_at: Time.current, expires_at: 5.years.from_now)

      old = approved.class.find(approved.id)
      expect(old).to be_status_revoked
      expect(old.metadata.dig("superseded", "by")).to eq(update.id)
      expect(citizen.reload.verified_identity_submission).to eq(update)
      expect(citizen.pending_identity_update).to be_nil
    end
  end

  describe "an approved name change" do
    let!(:request) do
      create(:name_change_request, user: citizen, new_first_name: "Marie", new_last_name: "Dupont")
        .tap { _1.update!(status: :approved, reviewed_by: create(:admin_user), reviewed_at: Time.current) }
    end

    it "doesn't suspend the BonID" do
      expect(approved.reload).to be_status_approved
    end

    it "can be withdrawn by the citizen, leaving the BonID as it was" do
      post withdraw_citizens_name_change_request_path(request)

      expect(request.reload).to be_withdrawn
      expect(approved.reload).to be_status_approved
      get citizens_dashboard_path
      expect(response.body).not_to include(CGI.escapeHTML(I18n.t("citizen_portal.update.name_change_title", locale: :fr)))
    end
  end
end
