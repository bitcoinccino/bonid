// app/javascript/controllers/lookup_modal_controller.js
//
// Drives the dashboard's scan card ("Verifye Sitwayen"), the only place a
// partner looks up a BonID:
//   * typed: 6 last characters of the BonID
//   * camera: "Eskane BonID" opens the camera inside the card itself (not in
//     a modal, which was buggy); a read QR code is looked up the same way
// Either way we open a modal that shows progressive status messages, POST to
// the bonid_lookups endpoint, then inject the returned result partial.

import { Controller } from "@hotwired/stimulus";
import * as Turbo from "@hotwired/turbo";
import { Html5Qrcode } from "html5-qrcode";
import { parseBonidQr } from "../lib/bonid_qr_payload";
import { scanMessages, scanOutcome, isVoterEligible } from "../lib/scan_status";

export default class extends Controller {
  static values = { url: String, openCamera: Boolean };
  static targets = [
    "modal", "status", "statusText", "result", "dialog", "content", "header", "floatingClose",
    "visual", "entry", "camera", "reader", "cameraMessage"
  ];

  connect() {
    if (!this.hasModalTarget) return;
    this._onHidden = this.onHidden.bind(this);
    this.modalTarget.addEventListener("hidden.bs.modal", this._onHidden);

    // Event delegation for result-frame actions (buttons live inside dynamically
    // injected turbo-stream content, so direct binding races with DOM updates).
    if (this.hasResultTarget) {
      this._onResultClick = this._handleResultClick.bind(this);
      this.resultTarget.addEventListener("click", this._onResultClick);
      this._onResultSubmit = this._handleResultSubmit.bind(this);
      this.resultTarget.addEventListener("submit", this._onResultSubmit);
    }

    // Opened from a "Scan BonID" link (?scan=1): start the camera, and drop
    // the flag from the address so a reload doesn't reopen it.
    if (this.openCameraValue) {
      const url = new URL(window.location.href);
      url.searchParams.delete("scan");
      window.history.replaceState(window.history.state, "", url.toString());
      requestAnimationFrame(() => this.openCamera());
    }
  }

  disconnect() {
    this._stopCamera();
    if (this.hasModalTarget) {
      this.modalTarget.removeEventListener("hidden.bs.modal", this._onHidden);
    }
    if (this.hasResultTarget && this._onResultClick) {
      this.resultTarget.removeEventListener("click", this._onResultClick);
      this.resultTarget.removeEventListener("submit", this._onResultSubmit);
    }
  }

  _handleResultClick(e) {
    // Photo enlarge
    const photo = e.target.closest("[data-photo-enlarge]");
    if (photo) {
      this._openPhotoEnlarge({ preventDefault: () => e.preventDefault(), currentTarget: photo });
      return;
    }
    // Confirm / Reject identity
    const confirmBtn = e.target.closest("[data-confirm-url]");
    if (confirmBtn && !confirmBtn.disabled) {
      this._confirmIdentity({ preventDefault: () => e.preventDefault(), currentTarget: confirmBtn });
      return;
    }
    // "New Lookup" / rescan — close modal so dashboard form is ready again
    const rescanBtn = e.target.closest('[data-action*="partner-scanner#rescan"]');
    if (rescanBtn) {
      e.preventDefault();
      const Modal = window.bootstrap?.Modal;
      if (Modal && this.hasModalTarget) {
        Modal.getOrCreateInstance(this.modalTarget).hide();
      }
    }
  }

  // "More than one match" card: look up again with the birth year
  _handleResultSubmit(e) {
    const form = e.target.closest("form[data-lookup-disambiguate]");
    if (!form) return;
    e.preventDefault();
    const bonid = form.querySelector("input[name='bonid']")?.value?.trim();
    const birthYear = form.querySelector("input[name='birth_year']")?.value?.trim();
    if (!bonid || !/^(19|20)\d{2}$/.test(birthYear || "")) return;
    this._runLookup({ bonid, birth_year: birthYear });
  }

  onHidden() {
    // Reset modal state for next open
    this.resetUI();
  }

  resetUI() {
    if (this.hasResultTarget) {
      this.resultTarget.innerHTML = "";
      this.resultTarget.classList.add("d-none");
    }
    if (this.hasStatusTarget) this.statusTarget.classList.remove("d-none");
    if (this.hasStatusTextTarget) this.statusTextTarget.textContent = this.msg.verifying;
    // Loading layout: fullscreen + dark gradient + no header + floating close
    if (this.hasDialogTarget) {
      this.dialogTarget.classList.add("modal-fullscreen");
      this.dialogTarget.classList.remove("modal-lg", "modal-dialog-centered", "modal-dialog-scrollable");
    }
    if (this.hasContentTarget) {
      this.contentTarget.style.background =
        "linear-gradient(135deg,#0d132d 0%,#1a2340 50%,#0d132d 100%)";
      this.contentTarget.style.boxShadow = "";
      this.contentTarget.style.borderRadius = "";
      this.contentTarget.style.overflow = "";
    }
    if (this.hasHeaderTarget) this.headerTarget.classList.add("d-none");
    if (this.hasFloatingCloseTarget) {
      this.floatingCloseTarget.classList.remove("d-none");
      this.floatingCloseTarget.classList.add("btn-close-white");
    }
    // Re-enable static backdrop + disabled ESC during loading (so user can't
    // accidentally cancel mid-lookup); showResult re-enables dismiss.
    if (this.hasModalTarget) {
      this.modalTarget.setAttribute("data-bs-backdrop", "static");
      this.modalTarget.setAttribute("data-bs-keyboard", "false");
    }
  }

  get msg() {
    if (!this._msg) this._msg = scanMessages(this.element);
    return this._msg;
  }

  setStatus(text) {
    if (this.hasStatusTextTarget) this.statusTextTarget.textContent = text;
  }

  showResult(html) {
    if (!this.hasResultTarget) return;
    // Swap to a centered modal-lg (xl stretched the card too wide). Show the
    // white header with its X so the result can always be closed; the result
    // partial's own coloured banner sits right under it.
    if (this.hasDialogTarget) {
      this.dialogTarget.classList.remove("modal-fullscreen");
      this.dialogTarget.classList.add("modal-lg", "modal-dialog-centered", "modal-dialog-scrollable");
    }
    if (this.hasContentTarget) {
      this.contentTarget.style.background = "#fff";
      this.contentTarget.style.boxShadow = "none";
      this.contentTarget.style.borderRadius = "16px";
      this.contentTarget.style.overflow = "hidden";
    }
    if (this.hasHeaderTarget) this.headerTarget.classList.remove("d-none");
    if (this.hasFloatingCloseTarget) this.floatingCloseTarget.classList.add("d-none");
    // Re-enable backdrop / ESC dismiss now that the lookup is done
    if (this.hasModalTarget) {
      this.modalTarget.removeAttribute("data-bs-backdrop");
      this.modalTarget.removeAttribute("data-bs-keyboard");
    }
    // Hide spinner, reveal result frame, then render the turbo-stream
    // (which targets `scan_result_frame` — id of the result target).
    this.statusTarget?.classList.add("d-none");
    this.resultTarget.classList.remove("d-none");
    Turbo.renderStreamMessage(html);
    // Action handlers (photo enlarge, confirm/reject, rescan) are wired via
    // event delegation on resultTarget (see _handleResultClick) — no per-render
    // binding needed.
  }

  _openPhotoEnlarge(e) {
    e.preventDefault();
    const photo = e.currentTarget;
    const url = photo.dataset.photoUrl || photo.src;
    const name = photo.dataset.personName || "Person";

    // Bootstrap modal-on-modal is unreliable when the inner modal is nested
    // inside the parent modal-body. Build a lightweight overlay on <body>.
    let overlay = document.getElementById("lookupPhotoOverlay");
    if (!overlay) {
      overlay = document.createElement("div");
      overlay.id = "lookupPhotoOverlay";
      overlay.style.cssText =
        "position:fixed;inset:0;background:rgba(0,0,0,0.92);" +
        "z-index:20000;display:flex;flex-direction:column;align-items:center;" +
        "justify-content:center;padding:2rem;cursor:zoom-out;";
      overlay.innerHTML =
        '<button type="button" aria-label="' + this.msg.close + '" ' +
        'style="position:absolute;top:1.25rem;right:1.5rem;background:transparent;' +
        'border:0;color:#fff;font-size:2rem;line-height:1;cursor:pointer;">×</button>' +
        '<div style="color:#fff;font-family:var(--font-heading);font-weight:600;' +
        'font-size:1.1rem;margin-bottom:1rem;text-align:center;" ' +
        'data-overlay-name></div>' +
        '<img alt="' + this.msg.enlarged_photo + '" data-overlay-img ' +
        'style="max-width:90vw;max-height:80vh;border-radius:12px;' +
        'box-shadow:0 8px 32px rgba(0,0,0,0.5);">' +
        '<div style="color:rgba(255,255,255,0.6);font-size:.8rem;margin-top:1rem;">' +
        this.msg.photo_close_hint + '</div>';
      document.body.appendChild(overlay);

      const close = () => {
        overlay.style.display = "none";
        document.removeEventListener("keydown", onKey);
      };
      const onKey = (ev) => { if (ev.key === "Escape") close(); };
      overlay.addEventListener("click", (ev) => {
        if (ev.target === overlay || ev.target.tagName === "BUTTON") close();
      });
      overlay._open = () => {
        overlay.style.display = "flex";
        document.addEventListener("keydown", onKey);
      };
    }

    overlay.querySelector("[data-overlay-img]").src = url;
    overlay.querySelector("[data-overlay-name]").textContent = name;
    overlay._open();
  }

  async _confirmIdentity(e) {
    e.preventDefault();
    const btn = e.currentTarget;
    const url = btn.dataset.confirmUrl;
    const confirmed = btn.dataset.confirmed;
    if (!url) return;

    const originalHtml = btn.innerHTML;
    btn.disabled = true;
    btn.innerHTML =
      '<i class="ri-loader-4-line" style="animation:spin 1s linear infinite"></i> Processing...';

    const formData = new FormData();
    formData.append("confirmed", confirmed);
    const csrf = document.querySelector('meta[name="csrf-token"]')?.content;
    if (csrf) formData.append("authenticity_token", csrf);

    try {
      const resp = await fetch(url, {
        method: "POST",
        headers: {
          Accept: "text/vnd.turbo-stream.html",
          "X-CSRF-Token": csrf || ""
        },
        body: formData,
        credentials: "same-origin"
      });
      if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
      const html = await resp.text();
      if (html.includes("turbo-stream")) {
        Turbo.renderStreamMessage(html);
        // Delegated click handler on resultTarget picks up the new buttons —
        // no re-bind needed.
      }
    } catch (err) {
      console.error("[lookup-modal] confirm failed:", err);
      btn.disabled = false;
      btn.innerHTML = originalHtml;
    }
  }

  // ── Manual-entry submit ────────────────────────────────────

  async submitManual(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const input = form.querySelector("input[name='bonid']");
    const bonid = input?.value?.trim().toUpperCase();
    if (!bonid || bonid.length === 0) return;

    await this._runLookup({ bonid });
  }

  // ── Camera (inside the card) ───────────────────────────────

  async openCamera(event) {
    event?.preventDefault();
    if (!this.hasReaderTarget) return;
    this._setCameraMessage("");
    // Keep the card exactly as tall as it is now; the camera fits inside it
    if (this.hasVisualTarget) {
      this.visualTarget.style.height = `${this.visualTarget.offsetHeight}px`;
      this.visualTarget.classList.add("is-camera");
    }
    this.entryTarget.classList.add("d-none");
    this.cameraTarget.classList.remove("d-none");
    this._scanned = false;

    try {
      this._qr = new Html5Qrcode(this.readerTarget.id);
      const box = Math.min(this.readerTarget.clientWidth, this.readerTarget.clientHeight);
      const side = Math.floor((box || 240) * 0.75);
      await this._qr.start(
        { facingMode: "environment" },
        { fps: 10, qrbox: { width: side, height: side }, aspectRatio: 1.0 },
        (text) => this._onQr(text),
        () => {} // "no QR in this frame" fires constantly; ignore
      );
    } catch (err) {
      console.error("[lookup-modal] camera failed:", err);
      const denied = err?.name === "NotAllowedError" || /permission/i.test(err?.message || err || "");
      await this.closeCamera();
      this._setCameraMessage(denied
        ? this.msg.camera_denied
        : this.msg.camera_unavailable);
    }
  }

  async closeCamera(event) {
    event?.preventDefault();
    await this._stopCamera();
    if (this.hasCameraTarget) this.cameraTarget.classList.add("d-none");
    if (this.hasEntryTarget) this.entryTarget.classList.remove("d-none");
    if (this.hasVisualTarget) {
      this.visualTarget.classList.remove("is-camera");
      this.visualTarget.style.height = "";
    }
  }

  async _onQr(text) {
    if (this._scanned) return;
    this._scanned = true;

    let fields;
    try {
      fields = parseBonidQr(text);
    } catch (_) {
      // Not a BonID QR: keep the camera open and say so
      this._setCameraMessage(this.msg.not_bonid_qr);
      setTimeout(() => { this._scanned = false; }, 1500);
      return;
    }

    await this.closeCamera();
    await this._runLookup(fields);
  }

  async _stopCamera() {
    const qr = this._qr;
    this._qr = null;
    if (!qr) return;
    try {
      if (qr.isScanning) await qr.stop();
      qr.clear();
    } catch (err) {
      console.error("[lookup-modal] camera stop failed:", err);
    }
  }

  _setCameraMessage(text) {
    if (!this.hasCameraMessageTarget) return;
    this.cameraMessageTarget.textContent = text;
    this.cameraMessageTarget.classList.toggle("d-none", !text);
  }

  // ── Lookup (typed or scanned) ──────────────────────────────

  async _runLookup(fields) {
    // Open the modal with the initial "Searching BonID..." status
    const Modal = window.bootstrap?.Modal;
    if (!Modal) {
      console.error("[lookup-modal] Bootstrap not loaded");
      return;
    }
    this.resetUI();
    Modal.getOrCreateInstance(this.modalTarget).show();

    // POST the lookup (run in parallel with a minimum-display floor so the
    // initial "Searching BonID..." message is always visible long enough)
    const formData = new FormData();
    formData.append("bonid_lookup[bonid]", fields.bonid);
    if (fields.qr_payload) formData.append("bonid_lookup[qr_payload]", fields.qr_payload);
    if (fields.wallet_token) formData.append("bonid_lookup[wallet_token]", fields.wallet_token);
    if (fields.timestamp) formData.append("bonid_lookup[timestamp]", fields.timestamp);
    if (fields.signature) formData.append("bonid_lookup[signature]", fields.signature);
    if (fields.birth_year) formData.append("bonid_lookup[birth_year]", fields.birth_year);
    const csrf = document.querySelector('meta[name="csrf-token"]')?.content;
    if (csrf) formData.append("bonid_lookup[authenticity_token]", csrf);

    const fetchPromise = fetch(this.urlValue, {
      method: "POST",
      headers: {
        Accept: "text/vnd.turbo-stream.html",
        "X-CSRF-Token": csrf || ""
      },
      body: formData,
      credentials: "same-origin"
    });

    try {
      // Hold "Searching BonID..." for at least 2.8s even if network is fast
      const [resp] = await Promise.all([fetchPromise, this._sleep(2800)]);

      if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
      const html = await resp.text();
      if (!html.includes("turbo-stream")) {
        throw new Error("Unexpected response");
      }

      // What the result card says (verified / photo check / several
      // matches / not found / expired QR), then the card itself.
      const outcome = scanOutcome(html);
      this.setStatus(this.msg[outcome.key]);

      if (outcome.key === "multiple") {
        await this._sleep(1200);
      } else if (!outcome.ok) {
        await this._sleep(2200);
      } else {
        await this._sleep(2800);
        if (isVoterEligible(html)) {
          this.setStatus(this.msg.eligible);
          await this._sleep(2800);
        }
      }
      this.showResult(html);
    } catch (err) {
      console.error("[lookup-modal] lookup failed:", err);
      this.setStatus(this.msg.error);
    }
  }

  _sleep(ms) {
    return new Promise((r) => setTimeout(r, ms));
  }
}
