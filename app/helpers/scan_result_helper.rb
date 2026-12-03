# frozen_string_literal: true

# Scan result cards (partner_portal/bonid_lookups/*) show the lookup's error
# message. BonidLookupService and the lookup controllers write those in
# English (they also go to the audit log), so the cards translate the known
# ones here. Unknown text (already translated, or new) is shown as is.
module ScanResultHelper
  SCAN_ERROR_KEYS = {
    "Missing BonID" => "err_missing",
    "You cannot verify your own BonID" => "err_own_bonid",
    "No matching BonID or BonTouris found for these digits" => "err_no_match_digits",
    "BonID has expired" => "err_expired",
    "BonTouris ID not found" => "err_bontouris_not_found",
    "No matching BonTouris found for suffix" => "err_no_bontouris_suffix",
    "No matching BonID found for suffix" => "err_no_bonid_suffix",
    "Invalid BonID format" => "err_invalid_format",
    "BonID not found" => "err_not_found",
    "Invalid QR payload" => "err_invalid_qr",
    "Invalid or tampered QR signature" => "err_tampered_qr",
    "Invalid timestamp format" => "err_invalid_timestamp",
    "More than one BonID matches these characters and birth year. Scan the QR code on the card." => "err_multi_with_year",
    "More than one BonID ends with these characters. Enter the birth year from the card, or scan the QR code." => "err_multi",
    "Too many failed attempts. Please try again later." => "err_too_many",
    "An unexpected error occurred." => "err_unexpected",
    "Unexpected server error occurred." => "err_server",
    "Submission not found." => "err_submission_not_found",
    "Kredi ou pa ase. Rechaje kont ou." => "err_no_credits",
  }.freeze

  def scan_error_text(message)
    return if message.blank?

    key = SCAN_ERROR_KEYS[message.to_s]
    key ? t("scan_result.#{key}") : message
  end
end
