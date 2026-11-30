import { Controller } from "@hotwired/stimulus"

// The new-video form's narrator preview: ▶ plays the chosen voice's shipped sample (pressing it again
// stops it). "Match the type" plays the type's voice, named in that option ("Match the type (Onyx)").
// Changing the voice stops a sample that's playing.
export default class extends Controller {
  static targets = ["select", "button"]
  static values = { samples: Object }

  disconnect() {
    this.stop()
  }

  toggle(event) {
    event.preventDefault()
    if (this.audio) return this.stop()

    const src = this.samplesValue[this.voice()]
    if (!src) return

    this.audio = new Audio(src)
    this.buttonTarget.setAttribute("aria-pressed", "true")
    this.audio.addEventListener("ended", () => this.stop())
    this.audio.play().catch(() => this.stop())
  }

  stop() {
    this.audio?.pause()
    this.audio = null
    if (this.hasButtonTarget) this.buttonTarget.setAttribute("aria-pressed", "false")
  }

  voice() {
    if (this.selectTarget.value) return this.selectTarget.value

    const match = this.selectTarget.selectedOptions[0]?.textContent.match(/\((\w+)\)/)
    return match ? match[1].toLowerCase() : null
  }
}
