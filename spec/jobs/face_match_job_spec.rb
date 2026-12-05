# frozen_string_literal: true

require "rails_helper"

RSpec.describe FaceMatchJob do
  describe "when AWS Rekognition is not configured" do
    it "records that the face checks were skipped instead of leaving them pending" do
      submission = instance_double(IdentitySubmission, status_pending?: true, metadata: {},
        selfie: double(attached?: true), cin_front: double(attached?: true))
      allow(IdentitySubmission).to receive(:find_by).with(id: 42).and_return(submission)
      allow(Rails.application.credentials).to receive(:dig).and_call_original
      allow(Rails.application.credentials).to receive(:dig).with(:aws, :rekognition, :access_key_id).and_return(nil)

      expect(submission).to receive(:update_column) do |column, value|
        expect(column).to eq(:metadata)
        expect(value["face_dedup"]).to include("skipped" => true, "reason" => "not_configured")
      end
      expect(FaceCollectionService).not_to receive(:search)

      described_class.perform_now(42)
    end
  end

  describe "surge handling" do
    include ActiveJob::TestHelper

    let(:metadata) { {} }
    let(:submission) do
      instance_double(IdentitySubmission, id: 42, user_id: 7, status_pending?: true, metadata: metadata,
        selfie: double(attached?: true, blob: double(download: "selfie-bytes")), cin_front: double(attached?: true))
    end
    let(:throttled) { Aws::Rekognition::Errors::ThrottlingException.new(nil, "Rate exceeded") }

    before do
      allow(IdentitySubmission).to receive(:find_by).with(id: 42).and_return(submission)
      allow(Rails.application.credentials).to receive(:dig).and_call_original
      allow(Rails.application.credentials).to receive(:dig).with(:aws, :rekognition, :access_key_id).and_return("AKIA-test")
      allow(submission).to receive(:update_column)
    end

    it "runs on its own queue with a Rekognition concurrency cap" do
      expect(described_class.new.queue_name).to eq("biometrics")
      expect(described_class.concurrency_key).to eq("rekognition")
      expect(described_class.concurrency_limit).to be >= 1
    end

    it "retries later when Rekognition throttles, instead of recording a failed check" do
      allow(FaceCollectionService).to receive(:search).and_raise(throttled)

      expect { described_class.perform_now(42) }.to have_enqueued_job(described_class).with(42)
      expect(submission).not_to have_received(:update_column)
    end

    it "records the duplicate search as not run (never 'clear') when it errors" do
      allow(FaceCollectionService).to receive(:search).and_return({ error: "AccessDenied" })
      allow(FaceMatchService).to receive(:call).and_return({ status: "match", similarity: 99.1 })
      allow(submission).to receive(:reload)

      described_class.perform_now(42)

      expect(submission).to have_received(:update_column).with(:metadata, hash_including(
        "face_dedup" => hash_including("skipped" => true, "reason" => "error")
      ))
    end
  end
end
