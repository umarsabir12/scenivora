import { Controller } from "@hotwired/stimulus"

// The Voice step's sample buttons: plays a voice's sample at the chosen speed (pressing it again
// stops it), picks that voice, and moves the waveform on its card. A sample made just now (Play on a
// voice with no sample yet) arrives with data-autoplay and starts by itself.
export default class extends Controller {
  static targets = ["player", "speed"]

  disconnect() {
    this.stop()
  }

  playerTargetConnected(button) {
    if (button.hasAttribute("data-autoplay")) {
      button.removeAttribute("data-autoplay")
      this.play(button)
    }
  }

  toggle(event) {
    event.preventDefault()
    const button = event.currentTarget
    const playing = this.current === button
    this.stop()
    if (!playing) this.play(button)
  }

  play(button) {
    const radio = button.closest("label")?.querySelector("input[type=radio]")
    if (radio) radio.checked = true

    this.audio = new Audio(button.dataset.src)
    this.audio.playbackRate = this.hasSpeedTarget ? Number(this.speedTarget.value) || 1 : 1
    this.current = button
    button.setAttribute("aria-pressed", "true")
    button.closest("label")?.querySelector(".studio-wave")?.classList.add("is-playing")
    this.audio.addEventListener("ended", () => this.stop())
    this.audio.play().catch(() => this.stop())
  }

  // The speed slider moved: a sample that's playing follows it.
  speed() {
    if (this.audio && this.hasSpeedTarget) this.audio.playbackRate = Number(this.speedTarget.value) || 1
  }

  stop() {
    this.audio?.pause()
    this.audio = null
    if (!this.current) return

    this.current.setAttribute("aria-pressed", "false")
    this.current.closest("label")?.querySelector(".studio-wave")?.classList.remove("is-playing")
    this.current = null
  }
}
