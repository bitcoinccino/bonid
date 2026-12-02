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
  eligible: "Eligible to vote"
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
