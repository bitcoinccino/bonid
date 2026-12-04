// app/javascript/controllers/profile_review_controller.js
import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "reviewPersonal",
    "reviewIdentification",
    "reviewAddress"
  ]

  // Localized copy from the page (citizen's portal language). Each label
  // falls back to English so the controller still works without them.
  //   labels: { full_name: "Non konplè", ..., date_format: "{day} {month} {year}" }
  //   months: ["", "janvye", ...]  (1-based, index 0 unused)
  static values = { labels: Object, months: Array }

  _l(key, fallback) {
    return (this.hasLabelsValue && this.labelsValue[key]) || fallback
  }

  connect() {
    // Listen for step changes on the same element
    this.element.addEventListener("wizard:stepChanged", this._onStep.bind(this))
  }

  // Direct event listener (more reliable than data-action for custom events)
  _onStep(event) {
    const step = event.detail?.step
    const totalSteps = this.element.querySelectorAll("[data-wizard-target='step']").length
    if (step === totalSteps) {
      this._populateFromForm()
    }
  }

  // Also callable via data-action as fallback
  onStepChanged(event) {
    this._onStep(event)
  }

  _populateFromForm() {
    const el = this.element

    // ── Personal ──
    if (this.hasReviewPersonalTarget) {
      const prefix     = this._sel(el, "user[prefix]")
      const firstName  = this._val(el, "user[first_name]")
      const middleName = this._val(el, "user[middle_name]")
      const suffix     = this._sel(el, "user[suffix]")
      const lastName   = this._val(el, "user[last_name]")
      const sex        = this._sel(el, "user[sex]")
      const nationality = this._val(el, "user[nationality]")
      const phone      = this._val(el, "user[phone]")
      const marital    = this._sel(el, "user[marital_status]")
      const dob        = this._date(el, "user[dob]")

      const fullName = [prefix, firstName, middleName, lastName, suffix].filter(Boolean).join(" ")

      // Only overwrite if at least one field has a value
      if (fullName || sex || dob || phone) {
        // Resolve each cell: form value first, then fall back to whatever the
        // server already rendered (handles locked fields that the form can't
        // round-trip — e.g. the verified-state DOB <input type="text"> has no
        // name attribute, so its value never reaches the JS).
        const t = this.reviewPersonalTarget
        this.reviewPersonalTarget.innerHTML = [
          this._row(t, "full_name", "Full Name", fullName),
          this._row(t, "sex", "Sex", sex),
          this._row(t, "dob", "Date of Birth", dob),
          this._row(t, "nationality", "Nationality", nationality),
          this._row(t, "phone", "Phone", phone, this._carrier(phone)),
          this._row(t, "marital_status", "Marital Status", marital)
        ].join("")
      }
    }

    // ── Identification ──
    if (this.hasReviewIdentificationTarget) {
      const idType   = this._sel(el, "user[id_type]")
      const idNumber = this._val(el, "user[id_number]")
      const ninu     = this._val(el, "user[ninu]")
      // Issuer is a read-only display filled from the type (no form field)
      const issuer   = el.querySelector("#citizen_document_issuer_display")?.value || ""
      const issued   = this._date(el, "user[id_issued_on]")
      const expires  = this._date(el, "user[id_expires_on]")
      const birthDept    = this._sel(el, "user[birth_department_id]")
      const birthCommune = this._sel(el, "user[birth_commune_id]")
      const birthPlace   = [birthCommune, birthDept].filter(Boolean).join(", ")

      if (idType || idNumber) {
        const t = this.reviewIdentificationTarget
        let html = this._row(t, "id_type", "ID Type", idType)
        // NINU + the document's own number, for CIN and passport alike.
        html += this._row(t, "ninu", "NINU", ninu)
        html += this._row(t, "id_number", "ID Number", idNumber)
        html += [
          this._row(t, "birth_place", "Place of Birth", birthPlace),
          this._row(t, "issued", "Issued", issued),
          this._row(t, "expires", "Expires", expires),
          this._row(t, "issuer", "Issuer", issuer)
        ].join("")
        this.reviewIdentificationTarget.innerHTML = html
      }
    }

    // ── Address: Haiti official format, or one line per part abroad ──
    if (this.hasReviewAddressTarget) {
      const A = (f) => `user[address_attributes][${f}]`
      const countryEl = this._field(el, A("country"))
      const countryValue = countryEl?.value || ""
      const country = this._sel(el, A("country")) || countryValue
      const isHaiti = countryValue === "" || countryValue === "Haiti" || countryValue === "HT"
      const lines = []

      if (isHaiti) {
        const section = this._sel(el, A("communal_section_id"))
        const street  = this._val(el, A("street_address"))
        const commune = this._sel(el, A("commune_id"))
        const postal  = this._val(el, A("postal_code"))
        if (section) lines.push(this._esc(section))
        if (street) lines.push(this._esc(street))
        if (postal && commune) lines.push(`${this._esc(postal.toUpperCase())}, ${this._esc(commune.toUpperCase())}`)
        if (lines.length) lines.push(this._esc((country || "Haiti").toUpperCase()))
      } else {
        // State as its code (FL), as on a US envelope
        const street  = this._val(el, A("street_address"))
        const street2 = this._val(el, A("street_address_2"))
        const city    = this._val(el, A("city"))
        const state   = this._field(el, A("state"))?.value?.trim() || ""
        const postal  = this._val(el, A("postal_code"))
        if (street) lines.push(this._esc(street))
        if (street2) lines.push(this._esc(street2))
        const cityLine = [ city, [ state, postal ].filter(Boolean).join(" ") ].filter(Boolean).join(", ")
        if (cityLine) lines.push(this._esc(cityLine))
        if (lines.length) lines.push(this._esc(country.toUpperCase()))
      }

      if (lines.length) {
        this.reviewAddressTarget.innerHTML = `<p class="mb-0 review-data-address">${lines.join("<br>")}</p>`
      }
    }
  }

  // ── Helpers ──
  // The address form has a Haiti block and an abroad block with the same
  // field names; use the one in the block that is showing (never a
  // disabled or hidden copy)
  _field(root, name, selector = "") {
    const all = Array.from(root.querySelectorAll(`${selector}[name="${name}"]`))
    const live = (f) => {
      if (f.disabled) return false
      const block = f.closest("#haiti_address_fields, #abroad_address_fields, [data-abroad-only]")
      return !block || block.style.display !== "none"
    }
    return all.find(live) || null
  }

  _val(root, name) {
    const el = this._field(root, name)
    return el?.value?.trim() || ""
  }

  _sel(root, name) {
    const el = this._field(root, name, "select")
    if (!el || el.selectedIndex < 0) return ""
    const opt = el.options[el.selectedIndex]
    return (opt && opt.value) ? opt.text.trim() : ""
  }

  _date(root, name) {
    // Single date input
    const val = this._val(root, name)
    if (val && val.includes("-")) {
      const [y, m, d] = val.split("-")
      return this._formatDate(y, m, d)
    }
    // Rails date selects fallback: user[id_issued_on(1i)]
    const base = name.replace(/\]$/, "")
    const y = this._val(root, `${base}(1i)]`)
    const m = this._val(root, `${base}(2i)]`)
    const d = this._val(root, `${base}(3i)]`)
    if (!y || !m || !d) return ""
    return this._formatDate(y, m, d)
  }

  _formatDate(y, m, d) {
    const fallback = ["", "January", "February", "March", "April", "May", "June",
                      "July", "August", "September", "October", "November", "December"]
    const months = (this.hasMonthsValue && this.monthsValue.length === 13) ? this.monthsValue : fallback
    const month = months[parseInt(m, 10)] || m
    return this._l("date_format", "{month} {day}, {year}")
      .replace("{month}", month).replace("{day}", parseInt(d, 10)).replace("{year}", y)
  }

  // One review cell: small label above the value (same markup as the
  // review_item helper). `extra` is trusted HTML.
  _row(target, key, fallback, formValue, extra = "") {
    const label = this._l(key, fallback)
    const value = this._resolve(target, key, formValue)
    const empty = value === null
    const shown = empty ? this._esc(this._l("empty", "Not provided")) : value
    return `<div class="review-item" data-review-key="${key}"><span class="review-label">${this._esc(label)}</span><span class="review-value${empty ? " is-empty" : ""}">${shown} ${extra}</span></div>`
  }

  _carrier(phone) {
    if (!phone) return ""
    const digits = phone.replace(/\D/g, "").replace(/^509/, "")
    const px = parseInt(digits.substring(0, 2), 10)
    const natcom = [28, 29, 35, 40, 41, 42, 43, 44, 45]
    const digicel = [31, 32, 33, 34, 36, 37, 38, 39, 46, 47, 48, 49]
    if (natcom.includes(px)) return '<span class="badge bg-light text-dark border ms-1" style="font-size: 0.7rem;">Natcom</span>'
    if (digicel.includes(px)) return '<span class="badge bg-light text-dark border ms-1" style="font-size: 0.7rem;">Digicel</span>'
    return ""
  }

  _esc(str) {
    if (!str) return ""
    const div = document.createElement("div")
    div.textContent = str
    return div.innerHTML
  }

  // Value the server already rendered for this key (handles locked fields
  // the form can't round-trip, e.g. the verified DOB has no input name).
  _existingValue(target, key) {
    if (!target) return ""
    const cell = target.querySelector(`.review-item[data-review-key="${key}"] .review-value`)
    if (!cell || cell.classList.contains("is-empty")) return ""
    const clone = cell.cloneNode(true)
    clone.querySelectorAll(".badge").forEach(b => b.remove())
    return clone.textContent.trim()
  }

  // Form value first, then what the server rendered, else null (empty).
  _resolve(target, key, formValue) {
    if (formValue) return this._esc(formValue)
    const existing = this._existingValue(target, key)
    return existing ? this._esc(existing) : null
  }
}
