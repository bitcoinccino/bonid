// app/javascript/lib/bonid_qr_payload.js
//
// Turns the text read from a QR code into the fields the bonid_lookups
// endpoint expects. Shared by the dashboard scan card (lookup-modal) and
// the Ajan scanner (partner-scanner) so both accept exactly the same codes.
//
// Returns { bonid, qr_payload?, timestamp?, signature? } or throws.
export function parseBonidQr(decodedText) {
  const text = (decodedText || "").trim();

  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch (_) {
    parsed = null; // not JSON: try the URL / raw ID formats below
  }

  if (parsed && typeof parsed === "object") {
    // Ed25519 v2: send the raw JSON so the server checks the signature
    if (parsed.v === 2 && parsed.sub && parsed.sig) return { bonid: parsed.sub, qr_payload: text };
    // Legacy HMAC: { bonid, timestamp, signature }
    if (parsed.bonid && parsed.timestamp && parsed.signature) return parsed;
    if (parsed.sub) return { bonid: parsed.sub, timestamp: "", signature: "" };
    throw new Error("Unrecognized JSON QR format.");
  }

  // Citizen wallet QR (dashboard "Voir QRcode"): a link carrying the
  // 60-second rotating token — /q/<token>, or the older
  // ?verification_token=<token>. The server resolves it to the BonID.
  const walletMatch = text.match(/\/q\/([1-9A-HJ-NP-Za-km-z]{16,})\/?(?:[?#]|$)/) ||
                      text.match(/[?&]verification_token=([A-Za-z0-9]+)/);
  if (walletMatch) return { bonid: "", wallet_token: walletMatch[1] };

  // BonTouris verification URL: ...?payload=<base64url JSON>
  const urlMatch = text.match(/[?&]payload=([A-Za-z0-9_-]+)/);
  if (urlMatch) {
    let payloadData;
    try {
      payloadData = JSON.parse(atob(urlMatch[1].replace(/-/g, "+").replace(/_/g, "/")));
    } catch (_) {
      throw new Error("Invalid BonTouris QR code format.");
    }
    if (!payloadData.sub) throw new Error("Invalid BonTouris QR code format.");
    return { bonid: payloadData.sub, timestamp: "", signature: "" };
  }

  // Raw citizen BonID (DV-1989-M-SE-P8697XDS) or BonTouris ID
  const bonidRegex = /^[A-Z]{2}-\d{4}-[A-Z]-[A-Z]+-[A-Z]\d{4}[A-Z0-9]{3}$/i;
  const bonTourisRegex = /^T-[A-Z]{2,3}-\d{4}-[A-Z]-[A-Z]{2,3}-P-\d{6}$/i;
  if (bonidRegex.test(text) || bonTourisRegex.test(text)) return { bonid: text, timestamp: "", signature: "" };

  throw new Error("Invalid QR code format.");
}
