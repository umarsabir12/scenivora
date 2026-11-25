import { Controller } from "@hotwired/stimulus"

// Preview film: plays each shot's chosen take one after another in a dialog, so the cut can be
// judged before joining. Nothing is joined or charged.
export default class extends Controller {
  static targets = ["dialog", "player", "label"]
  static values = { clips: Array }

  open() {
    if (this.clipsValue.length === 0) return

    this.index = 0
    this.dialogTarget.showModal()
    this.play()
  }

  next() {
    if (this.index + 1 >= this.clipsValue.length) return

    this.index += 1
    this.play()
  }

  play() {
    const clip = this.clipsValue[this.index]
    this.labelTarget.textContent = `${clip.label} (${this.index + 1} of ${this.clipsValue.length})`
    this.playerTarget.src = clip.url
    this.playerTarget.play().catch(() => {})
  }

  stop() {
    this.playerTarget.pause()
  }

  close() {
    this.dialogTarget.close()
  }

  // A click on the dimmed backdrop lands on the dialog itself.
  outside(event) {
    if (event.target === this.dialogTarget) this.close()
  }
}
