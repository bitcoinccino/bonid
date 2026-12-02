import { Controller } from "@hotwired/stimulus"

// Correction request form: the citizen ticks what to correct; only the
// ticked fields show as "current → new", and Send stays disabled until at
// least one is ticked. Unticked fields keep their current value server-side
// (NameChangeRequest#keep_unticked_fields), so hidden inputs are harmless.
// The document dropzone shows the chosen file's name.
export default class extends Controller {
  static targets = ["choice", "row", "changes", "submit", "file", "fileName"]

  connect() {
    this.toggle()
  }

  toggle() {
    const ticked = this.choiceTargets.filter(c => c.checked).map(c => c.value)

    this.rowTargets.forEach(row => {
      const on = ticked.includes(row.dataset.field)
      row.hidden = !on
      row.querySelectorAll("input").forEach(i => { i.required = on && row.dataset.field !== "middle_name" })
    })

    if (this.hasChangesTarget) this.changesTarget.hidden = ticked.length === 0
    if (this.hasSubmitTarget) this.submitTarget.disabled = ticked.length === 0
  }

  pickFile() {
    if (!this.hasFileTarget || !this.hasFileNameTarget) return

    const file = this.fileTarget.files[0]
    this.fileNameTarget.textContent = file ? file.name : this.fileNameTarget.dataset.empty
    this.fileTarget.closest(".correction-drop")?.classList.toggle("has-file", !!file)
  }
}
