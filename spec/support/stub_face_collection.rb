# frozen_string_literal: true

# Approving a submission indexes its selfie in the AWS Rekognition face
# collection (IdentitySubmission#index_face_in_collection). Every factory
# submission carries a selfie, so without this each approval in the suite
# would call AWS for real and wait on the network. FaceCollectionService's
# own spec stubs the Rekognition client instead, so it's left alone.
RSpec.configure do |config|
  config.before do |example|
    next if example.metadata[:described_class] == FaceCollectionService

    allow(FaceCollectionService).to receive(:index).and_return(nil)
    allow(FaceCollectionService).to receive(:search).and_return({ duplicate: false })
    allow(FaceCollectionService).to receive(:remove).and_return(nil)
  end
end
