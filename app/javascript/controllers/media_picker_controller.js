import { Controller } from "@hotwired/stimulus"

// "My media" on a film shot's start frame: opens the list of the user's pictures with its form
// pointed at that shot, so clicking a picture makes it the shot's start frame.
export default class extends Controller {
  static targets = ["dialog", "form", "label"]

  open({ params: { url, label } }) {
    if (this.hasFormTarget) this.formTarget.action = url
    this.labelTarget.textContent = label
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  // A click on the dimmed backdrop lands on the dialog itself.
  outside(event) {
    if (event.target === this.dialogTarget) this.close()
  }
}
