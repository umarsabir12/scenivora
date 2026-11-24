import { Controller } from "@hotwired/stimulus"

// Publish's "Upload to YouTube" form: shows the publish time only for a scheduled upload, and sends
// that time as UTC (the browser knows the user's time zone; the server doesn't).
export default class extends Controller {
  static targets = ["when", "local", "utc"]

  connect() {
    this.toggle()
  }

  toggle() {
    const scheduled = this.element.querySelector("input[name=privacy]:checked")?.value === "scheduled"
    this.whenTarget.hidden = !scheduled
    this.localTarget.required = scheduled
  }

  submit() {
    const local = this.localTarget.value
    this.utcTarget.value = local ? new Date(local).toISOString() : ""
  }
}
