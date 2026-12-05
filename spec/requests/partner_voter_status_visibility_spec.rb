# frozen_string_literal: true

require "rails_helper"

# Voter status is civic data. Only the CEP sees it when scanning a BonID,
# and only during an active election. A bank's scan must neither show it
# nor create a voter record.
RSpec.describe "Voter status on a partner BonID scan", type: :request do
  before do
    allow_any_instance_of(IdentitySubmission).to receive(:auto_link_verified_user_to_officer)
    allow_any_instance_of(IdentitySubmission).to receive(:ensure_user_bonid_and_qr_if_approved)
    allow_any_instance_of(IdentitySubmission).to receive(:regenerate_combined_qr_if_approved)
    allow_any_instance_of(IdentitySubmission).to receive(:generate_secure_qr_if_approved)
    allow_any_instance_of(IdentitySubmission).to receive(:copy_selfie_to_user_photo)
    allow_any_instance_of(IdentitySubmission).to receive(:index_face_in_collection)
    allow_any_instance_of(IdentitySubmission).to receive(:selfie_must_be_attached)
    allow_any_instance_of(IdentitySubmission).to receive(:validate_host_country_id_attached)

    redis = instance_double(Redis, get: nil, incr: 1, expire: true, del: 1)
    allow(Redis).to receive(:new).and_return(redis)
  end

  let(:stream) { { "Accept" => "text/vnd.turbo-stream.html" } }
  let(:citizen) { create(:user, :domestic, dob: 30.years.ago) }
  let!(:submission) do
    create(:identity_submission, :approved, user: citizen, country_of_residence: "HT",
           metadata: { "face_collection" => { "face_id" => "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee" },
                       "face_match" => { "status" => "match", "similarity" => 98.5 } })
  end
  let!(:election) { create(:bonvote_election, :open) }

  def partner_admin_for(partner)
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end

  def partner_with(**attrs)
    create(:partner, verified_at: Time.current, guidelines_accepted_at: Time.current,
           guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION, **attrs)
  end

  def scan_wallet_qr
    submission.rotate_qr_for_citizen!
    post partner_portal_bonid_lookups_path,
         params: { bonid_lookup: { bonid: "", wallet_token: submission.reload.verification_token } }, headers: stream
  end

  it "a bank sees identity only and creates no voter record" do
    sign_in partner_admin_for(partner_with(sector: "finance", department_sector: "commercial_bank")), scope: :partner_admin

    expect { scan_wallet_qr }.not_to change(VoterEligibilityRecord, :count)
    expect(response.body).to include('data-result-type="valid"')
    expect(response.body).not_to include('class="voter-eligibility-subcard')
  end

  it "the CEP sees voter status during an active election" do
    sign_in partner_admin_for(partner_with(sector: "cep")), scope: :partner_admin

    scan_wallet_qr
    expect(response.body).to include('data-result-type="valid"')
    expect(response.body).to match(/class="voter-eligibility-subcard voter-eligibility--eligible"/)
  end

  it "the CEP sees no voter status when no election is active" do
    election.update_columns(status: "closed")
    sign_in partner_admin_for(partner_with(sector: "cep")), scope: :partner_admin

    expect { scan_wallet_qr }.not_to change(VoterEligibilityRecord, :count)
    expect(response.body).not_to include('class="voter-eligibility-subcard')
  end

  it "the public verification page never shows voter status" do
    get "/q/#{submission.tap(&:rotate_qr_for_citizen!).reload.verification_token}"
    follow_redirect!
    expect(response.body).not_to match(/class="voter-eligibility|Kalifye pou vote|Eligible to vote/i)
  end
end
