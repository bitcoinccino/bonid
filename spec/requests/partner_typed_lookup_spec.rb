# frozen_string_literal: true

require "rails_helper"

# Typed (6-character) BonID lookups in the partner portal.
RSpec.describe "Partner typed BonID lookup", type: :request do
  let(:partner) do
    create(:partner, sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current,
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end
  let(:stream) { { "Accept" => "text/vnd.turbo-stream.html" } }

  def approved_with_bonid(bonid, verified_at: Time.current)
    create(:identity_submission, :approved).tap { |s| s.update_columns(bonid: bonid, verified_at: verified_at) }
  end

  def type_code(code, **extra)
    post partner_portal_bonid_lookups_path, params: { bonid_lookup: { bonid: code, **extra } }, headers: stream
  end

  def confirm!(submission, confirmed: true)
    post confirm_partner_portal_bonid_lookup_path(submission.id), params: { confirmed: confirmed.to_s }, headers: stream
  end

  before do
    redis = instance_double(Redis, get: nil, incr: 1, expire: true, del: 1)
    allow(Redis).to receive(:new).and_return(redis)
    sign_in admin, scope: :partner_admin
  end

  let!(:citizen) { approved_with_bonid("DL-1988-M-OU-P8697XDS") }
  let(:user) { citizen.user }

  describe "the Visual Verification Required card" do
    it "shows only the photo, full name, masked BonID and expiry" do
      user.update_columns(first_name: "Davidson", last_name: "Louis", dob: Date.new(1988, 6, 17))

      type_code("697XDS")

      expect(response.body).to include("Visual Verification Required", "Davidson Louis")
      expect(response.body).not_to include("Date of Birth", "Jun 17, 1988", "Marital Status", "Medical Information")
    end
  end

  describe "Confirm Identity" do
    it "reveals the full profile for the citizen this session just looked up" do
      type_code("697XDS")
      confirm!(citizen)

      expect(response.body).to include('data-result-type="valid"').or include("Date of Birth")
    end

    it "refuses a submission this session never looked up" do
      other = approved_with_bonid("JP-1975-F-ND-P3111ABC")
      type_code("697XDS")

      expect { confirm!(other) }.not_to change(QrScan, :count)
      expect(response.body).to include('data-result-type="invalid"')
    end

    it "Not a Match records the mismatch and reveals nothing" do
      type_code("697XDS")

      expect { confirm!(citizen, confirmed: false) }.to change(PartnerAuditLog, :count).by(1)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("scan_result_frame")
      expect(response.body).not_to include("Date of Birth")
    end

    it "can't be replayed once used" do
      type_code("697XDS")
      confirm!(citizen)

      expect { confirm!(citizen) }.not_to change(QrScan, :count)
      expect(response.body).to include('data-result-type="invalid"')
    end
  end

  describe "medical info on the verified card" do
    before { HealthProfile.create!(user: user, blood_type: "A+", organ_donor: true) }

    it "is hidden from a bank" do
      type_code("697XDS")
      confirm!(citizen)

      expect(response.body).not_to include("Medical Information", "Blood Type")
    end

    it "is shown to a hospital" do
      partner.update_columns(sector: "healthcare", department_sector: "hospital")
      type_code("697XDS")
      confirm!(citizen)

      expect(response.body).to include("Medical Information", "A+", "Organ Donor")
    end

    it "is never on the pending card, even for a hospital" do
      partner.update_columns(sector: "healthcare", department_sector: "hospital")
      type_code("697XDS")

      expect(response.body).not_to include("Medical Information", "Blood Type")
    end
  end

  describe "audit trail" do
    include ActiveJob::TestHelper

    def mail_jobs(mailer)
      enqueued_jobs.count { |j| j["arguments"]&.first == mailer }
    end

    it "showing the card writes a staff-attributed audit entry, no scan and no citizen alert" do
      expect { type_code("697XDS") }.not_to change(QrScan, :count)
      expect(QrScanLog.count).to eq(0)
      expect(mail_jobs("Citizens::QrScanMailer")).to eq(0)

      entry = PartnerAuditLog.where(event: "typed_lookup_shown").last
      expect(entry.partner).to eq(partner)
      expect(entry.metadata).to include("staff_id" => admin.id, "submission_id" => citizen.id)
    end

    it "Confirm Identity records the staff member and alerts the citizen once" do
      type_code("697XDS")

      expect { confirm!(citizen) }.to change(QrScan, :count).by(1)
      expect(QrScan.last.metadata).to include("staff_id" => admin.id, "suffix_lookup" => true)
      expect(PartnerAuditLog.where(event: "identity_confirmed").last.metadata).to include("staff_id" => admin.id)
      expect(mail_jobs("Citizens::QrScanMailer")).to eq(1)
    end

    it "Not a Match records the partner and staff member, and tells nobody" do
      type_code("697XDS")

      expect { confirm!(citizen, confirmed: false) }.to change(FailedBonidLookup, :count).by(1)
      failed = FailedBonidLookup.last
      expect(failed).to have_attributes(partner_id: partner.id, reported_by_id: admin.id, reason: "identity_mismatch")
      expect(PartnerAuditLog.where(event: "identity_mismatch").last.metadata).to include("staff_id" => admin.id)
      expect(enqueued_jobs.select { |j| j["job_class"] == "ActionMailer::MailDeliveryJob" }).to be_empty
    end

    describe "repeated mismatches on one BonID" do
      def mismatch!
        type_code("697XDS")
        confirm!(citizen, confirmed: false)
      end

      it "stays silent for 1 and 2 in 24 hours" do
        2.times { mismatch! }

        expect(mail_jobs("Citizens::SecurityMailer")).to eq(0)
        expect(mail_jobs("Admin::AdminMailer")).to eq(0)
      end

      it "emails the citizen and admins on the 3rd, and flags it in the audit log" do
        3.times { mismatch! }

        expect(mail_jobs("Citizens::SecurityMailer")).to eq(1)
        expect(mail_jobs("Admin::AdminMailer")).to eq(1)
        expect(PartnerAuditLog.where(event: "repeated_identity_mismatch").count).to eq(1)
      end

      it "doesn't email again on the 4th" do
        4.times { mismatch! }

        expect(mail_jobs("Citizens::SecurityMailer")).to eq(1)
      end

      it "doesn't count mismatches older than 24 hours" do
        2.times { mismatch! }
        FailedBonidLookup.update_all(created_at: 25.hours.ago)
        mismatch!

        expect(mail_jobs("Citizens::SecurityMailer")).to eq(0)
      end
    end
  end

  describe "a code that matches more than one BonID" do
    let!(:twin) { approved_with_bonid("JP-1975-F-ND-P3697XDS", verified_at: 1.hour.ago) }

    it "shows nobody and asks for the birth year" do
      type_code("697XDS")

      expect(response.body).to include('data-result-type="multiple_matches"', "data-lookup-disambiguate")
      expect(response.body).not_to include("Visual Verification Required")
    end

    it "shows the right person once the birth year is given" do
      user.update_columns(first_name: "Davidson")

      type_code("697XDS", birth_year: "1988")

      expect(response.body).to include("Visual Verification Required", "Davidson")
    end
  end
end
