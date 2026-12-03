# frozen_string_literal: true

# LookupAttemptLog
# ================
# A failed BonID lookup (code not found, bad or expired QR, …) is written to
# the partner's security log (PartnerAuditLog, event "lookup_failed") with
# who tried it, from where, and the last 6 characters typed.
#
# Not a QrScan on purpose: a failed attempt has no citizen, and qr_scans
# feeds the citizen's own scan history and alerts, partner billing and
# verification history, admin pages and the API. Nothing is charged and no
# citizen is notified. Agent Analytics shows these next to the scans.
class LookupAttemptLog
  EVENT = "lookup_failed"

  # Asking for the birth year is a step, not a failure
  NOT_FAILURES = %i[multiple_matches].freeze

  def self.record!(partner:, staff:, input:, via:, status:, request: nil)
    return if partner.nil? || NOT_FAILURES.include?(status&.to_sym)

    PartnerAuditLog.log!(partner, staff, EVENT, {
      via:        via.to_s,
      status:     status.to_s,
      # Only what was typed, trimmed to the last 6 letters/digits; a QR
      # payload is never stored
      attempted:  via.to_s == "manual" ? input.to_s.upcase.gsub(/[^A-Z0-9]/, "").last(6).presence : nil,
      staff_id:   staff&.id,
      staff_name: staff&.full_name,
      ip_address: request&.remote_ip,
      at:         Time.current.iso8601
    })
  rescue StandardError => e
    Rails.logger.error("[LookupAttemptLog] #{e.class}: #{e.message}")
    nil
  end
end
