import { Controller } from "@hotwired/stimulus"

// A pop-up (<dialog>): open() shows it, close() or a click on the dimmed backdrop hides it. Used by
// the storyboard's Voice pop-up; any sample still playing stops when it closes.
export default class extends Controller {
  static targets = ["dialog"]

  open(event) {
    event?.preventDefault()
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.querySelectorAll("[aria-pressed=true]").forEach((button) => button.click())
    this.dialogTarget.close()
  }

  // A click on the dimmed backdrop lands on the dialog itself.
  backdrop(event) {
    if (event.target === this.dialogTarget) this.close()
  }
}
