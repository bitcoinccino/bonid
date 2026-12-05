# frozen_string_literal: true

FactoryBot.define do
  factory :identity_submission do
    association :user
    association :partner

    id_type { :cin }
    submission_type { :initial }
    status { :pending }

    bonid { user.bonid }
    verification_token { SecureRandom.hex(16) }
    sequence(:document_number) { |n| format("C%08d", n) }              # CIN card number (9 characters)
    sequence(:ninu) { |n| format("%010d", 1_000_000_000 + n) }         # 10-digit NINU
    country_of_residence { "HT" }

    # Bypass selfie attachment validation by marking liveness as reused
    metadata { { "liveness" => { "reused" => true } } }

    verified_at { nil }
    expires_at  { nil }

    public_qr_png_base64 { "data:image/png;base64,fake_qr_base64" }
    secure_qr_png_base64 { "data:image/png;base64,fake_secure_qr_base64" }

    # CIN submissions require front + back images (id_document_must_be_attached).
    # Every citizen submission carries a liveness selfie: approval requires
    # one, since it becomes the citizen's only photo.
    after(:build) do |submission|
      png = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
      unless submission.selfie.attached? || submission.submission_type.to_s == "visitor"
        submission.selfie.attach(io: StringIO.new(png), filename: "selfie.png", content_type: "image/png")
      end
      # Living abroad: how they're Haitian, and a proof of address
      submission.diaspora_connection ||= "haitian_abroad" if submission.diaspora? && submission.submission_type.to_s != "visitor"
      if submission.diaspora? && submission.submission_type.to_s != "visitor" &&
         !submission.diaspora_proof_of_address.attached? && !submission.additional_proof.attached?
        submission.diaspora_proof_of_address.attach(io: StringIO.new(png), filename: "bill.png", content_type: "image/png")
      end
      next unless submission.id_type.to_s == "cin"

      %i[cin_front cin_back].each do |side|
        next if submission.public_send(side).attached?

        submission.public_send(side).attach(io: StringIO.new(png), filename: "#{side}.png", content_type: "image/png")
      end
    end

    trait :pending do
      status { :pending }
      verified_at { nil }
      expires_at { nil }
    end

    trait :approved do
      status { :approved }
      verified_at { Time.current }
      expires_at { 1.year.from_now }
    end

    trait :rejected do
      status { :rejected }
      rejection_reason { "blurry_documents" }
    end

    trait :reissue do
      submission_type { :reissue }
      reason { "Lost ID" }
      status { :pending }
    end
  end
end
