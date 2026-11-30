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
end
