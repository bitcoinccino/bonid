# frozen_string_literal: true

# Photo links handed to partners. Rails' default blob links never expire, so
# a URL saved in a partner's logs would open the citizen's selfie forever.
# These stop working after 10 minutes (or when the consent's data window
# closes, whichever is first), with a 2-minute floor so a server has time
# to download it.
module ExpiringPhotoUrl
  TTL   = 10.minutes
  FLOOR = 2.minutes

  module_function

  def for(attachment, host:, consent: nil)
    return nil unless attachment.respond_to?(:attached?) && attachment.attached?

    Rails.application.routes.url_helpers.rails_blob_url(attachment, host: host, expires_in: ttl(consent))
  end

  def ttl(consent)
    return TTL unless consent&.decided_at && consent.respond_to?(:data_access_window)

    remaining = (consent.decided_at + consent.data_access_window - Time.current).to_i
    remaining.clamp(FLOOR.to_i, TTL.to_i).seconds
  end
end
