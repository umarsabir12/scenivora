import { Controller } from "@hotwired/stimulus"

// Shows how many characters a field has against its limit (its maxlength), amber near the end.
export default class extends Controller {
  static targets = ["field", "output"]

  connect() {
    this.update()
  }

  update() {
    const max = Number(this.fieldTarget.maxLength) || 0
    const length = this.fieldTarget.value.length
    this.outputTarget.textContent = `${length} / ${max}`
    this.outputTarget.classList.toggle("text-amber-300", max > 0 && length > max * 0.9)
  }
}
