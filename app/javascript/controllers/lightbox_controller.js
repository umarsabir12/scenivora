import { Controller } from "@hotwired/stimulus"

// Shows an image full size in a dialog on the same page. Escape, the close button or a click
// anywhere on the dialog outside a [data-lightbox-keep] panel closes it.
export default class extends Controller {
  static targets = ["dialog"]

  open(event) {
    event.preventDefault()
    this.dialogTarget.showModal()
  }

  close(event) {
    if (event?.target.closest("[data-lightbox-keep]")) return

    this.hide()
  }

  hide() {
    this.dialogTarget.close()
  }

  // A closed dialog's video stops playing.
  stop() {
    this.dialogTarget.querySelectorAll("video").forEach((video) => video.pause())
  }

  // A page refresh (a job finishing) would otherwise take "open" off the dialog being looked at.
  keepOpen(event) {
    if (event.detail.attributeName === "open") event.preventDefault()
  }
}
