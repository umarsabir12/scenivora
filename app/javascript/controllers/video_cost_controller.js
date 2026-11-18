import { Controller } from "@hotwired/stimulus"

// Shows what a Create video clip will cost as its length and quality change: seconds times the
// credits per second for the chosen quality.
export default class extends Controller {
  static targets = ["total"]
  static values = { rates: Object }

  connect() {
    this.update()
  }

  update() {
    const duration = Number(this.checked("duration") || 0)
    const credits = duration * (this.ratesValue[this.checked("resolution")] || 0)
    this.totalTarget.textContent = `${credits} credits`
  }

  checked(field) {
    return this.element.querySelector(`input[name='creation[options][${field}]']:checked`)?.value
  }
}
