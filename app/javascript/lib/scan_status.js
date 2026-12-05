// One set of status messages for every BonID scanner (partner + agent
// dashboard pop-up, agent Scans page, officer scan page), so the same step
// reads the same everywhere. The translated text comes from
// config/locales/scan_status.*.yml via the scanner element's
// data-scan-messages attribute (helper: scan_status_messages_json);
// English is the fallback.

const FALLBACK = {
  reading: "Reading QR code…",
  verifying: "Verifying ID…",
  verified: "BonID verified",
  verified_tourist: "BonTouris verified",
  check_photo: "Check that the photo matches the person",
  multiple: "More than one match: enter the birth year",
  not_found: "No BonID matches this code",
  qr_expired: "This QR code expired: ask the citizen to refresh it",
  not_bonid_qr: "This isn't a BonID QR code. Try again.",
  wrong_format: "Enter the last 6 characters of the BonID",
  error: "Couldn't reach BonID. Try again.",
  eligible: "Eligible to vote",
  camera_requesting: "Requesting camera…",
  camera_label: "Camera %{n}",
  camera_denied: "Camera access was blocked. Allow the camera in your browser, or enter the 6 characters.",
  camera_none: "No camera found. Enter the last 6 characters of the BonID.",
  camera_unavailable: "The camera isn't available. Enter the last 6 characters of the BonID.",
  camera_ready: "Ready to scan the QR code.",
  camera_failed: "The camera didn't start. Enter the 6 characters instead.",
  camera_no_active: "No active camera.",
  flash_on: "Flashlight on.",
  flash_off: "Flashlight off.",
  flash_failed: "Couldn't switch the flashlight.",
  flash_unavailable: "This camera has no flashlight.",
  no_image: "No image selected.",
  image_type: "Upload a PNG or JPEG image.",
  confirm_failed: "Couldn't save your answer. Try again.",
  identity_confirmed: "Identity confirmed.",
  mismatch_reported: "Identity mismatch reported.",
  position_qr: "Place the QR code inside the frame",
  move_closer: "Move closer to the QR code",
  hold_steady: "Hold steady — scanning…",
  enlarged_photo: "Enlarged photo",
  close: "Close",
  photo_close_hint: "Click outside or press Esc to close"
};

export function scanMessages(element) {
  try {
    return { ...FALLBACK, ...JSON.parse(element?.dataset?.scanMessages || "{}") };
  } catch (_) {
    return { ...FALLBACK };
  }
}

// What the server's result card says, read from its data-result-type
// (and data-result-status on the "invalid" card).
//   key:  message key above
//   tone: success | warning | danger (status-line colour + beep)
export function scanOutcome(html) {
  const type = (html.match(/data-result-type=["']([a-z_]+)["']/) || [])[1];
  const status = (html.match(/data-result-status=["']([a-z_]+)["']/) || [])[1];

  switch (type) {
    case "valid":
    case "alert":
      return { key: "verified", tone: "success", ok: true };
    case "visitor_valid":
      return { key: "verified_tourist", tone: "success", ok: true };
    case "pending_confirmation":
      return { key: "check_photo", tone: "warning", ok: true };
    case "multiple_matches":
      return { key: "multiple", tone: "warning", ok: true };
    case "invalid":
      return { key: status === "expired_or_not_found" ? "qr_expired" : "not_found", tone: "danger", ok: false };
    case "mismatch":
      return { key: "not_found", tone: "danger", ok: false };
    default:
      return { key: "verified", tone: "success", ok: true };
  }
}

// Only the "eligible" voter sub-card (CEP scans only) — not the
// "ineligible" one, and not the card's inline CSS, which names the class too.
export function isVoterEligible(html) {
  return /class="[^"]*\bvoter-eligibility--eligible\b/.test(html);
}
