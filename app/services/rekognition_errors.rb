# frozen_string_literal: true

require "aws-sdk-rekognition"

# AWS Rekognition errors that mean "too many requests right now", not "this
# image is bad". The face services re-raise these instead of recording a
# result, so FaceMatchJob can wait and retry; under a registration surge
# they would otherwise turn into a permanent "error" (or, for the 1:N
# duplicate search, a check that never ran).
module RekognitionErrors
  THROTTLED = [
    Aws::Rekognition::Errors::ProvisionedThroughputExceededException,
    Aws::Rekognition::Errors::ThrottlingException,
    Aws::Rekognition::Errors::LimitExceededException
  ].freeze

  def self.throttled?(error)
    THROTTLED.any? { |klass| error.is_a?(klass) }
  end
end
