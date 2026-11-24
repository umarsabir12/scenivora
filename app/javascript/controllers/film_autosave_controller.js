import { Controller } from "@hotwired/stimulus"

// A Video studio film page: each shot's narration and scene save themselves shortly after typing
// stops (a JSON PATCH of the field's data-autosave-attribute to its data-autosave-url). Any form on the page (a take, an engine, Add shot, Join...) waits
// for unsaved descriptions to save first, then goes ahead, so a paid take is never made from older
// text and nothing typed is lost when the page reloads. Each save reports to its field with a
// "film-autosave:state" event (saving, saved or failed).
export default class extends Controller {
  static DELAY = 700

  connect() {
    this.beforeSubmit = this.beforeSubmit.bind(this)
    this.element.addEventListener("submit", this.beforeSubmit, true)
  }

  disconnect() {
    this.element.removeEventListener("submit", this.beforeSubmit, true)
  }

  typed(event) {
    const field = event.target
    field.dataset.dirty = "true"
    clearTimeout(field.autosaveTimer)
    field.autosaveTimer = setTimeout(() => this.save(field), this.constructor.DELAY)
  }

  save(field) {
    clearTimeout(field.autosaveTimer)
    if (field.dataset.dirty !== "true") return Promise.resolve()

    const value = field.value
    this.report(field, "saving")
    const token = document.querySelector("meta[name=csrf-token]")?.content
    return fetch(field.dataset.autosaveUrl, {
      method: "PATCH", keepalive: true,
      headers: { "Content-Type": "application/json", "Accept": "application/json", "X-CSRF-Token": token },
      body: JSON.stringify({ film_shot: { [field.dataset.autosaveAttribute]: value } })
    }).then((response) => {
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      if (field.value === value) delete field.dataset.dirty
      this.report(field, "saved")
    }).catch(() => this.report(field, "failed"))
  }

  // Holds a form until the unsaved descriptions are saved, then sends it again.
  beforeSubmit(event) {
    const dirty = [ ...this.element.querySelectorAll("textarea[data-autosave-url]") ].filter((field) => field.dataset.dirty === "true")
    if (dirty.length === 0) return

    event.preventDefault()
    event.stopImmediatePropagation()
    const form = event.target
    const submitter = event.submitter
    Promise.all(dirty.map((field) => this.save(field))).then(() => form.requestSubmit(submitter))
  }

  report(field, state) {
    field.dispatchEvent(new CustomEvent("film-autosave:state", { detail: { state }, bubbles: true }))
  }
}
