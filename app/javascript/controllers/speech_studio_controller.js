import { Controller } from "@hotwired/stimulus"

// Text to speech's form and monitor: the Voice row shows the voice picked (and closes once a voice
// card is picked; playing a sample picks the voice but leaves the row open), and the monitor counts the script's characters, estimates how long it will run (about
// 150 words a minute at 1x), shows the chosen voice and speed, and works out the cost (credits per
// started 1,000 characters). The play buttons preview a voice's sample (and pick that voice) while
// the waveform moves. Generate is disabled when the balance can't cover it; the server checks again.
export default class extends Controller {
  static targets = ["engineCard", "input", "count", "speed", "speedOutput", "player", "wave", "status", "voiceName", "voiceNote",
                    "engine", "readVoice", "readSpeed", "readLength", "readDuration", "total", "balance", "generate",
                    "voiceRowName", "voiceRowNote"]
  static values = { prices: Object, voices: Object, balance: Number }

  connect() {
    this.update()
  }

  disconnect() {
    this.stop()
  }

  update() {
    const key = this.element.querySelector("input[name='creation[model_key]']:checked")?.value
    const voice = this.element.querySelector("input[name='creation[options][voice]']:checked")?.value || ""
    const speed = Number(this.speedTarget.value) || 1
    const text = this.inputTarget.value
    const characters = text.length
    const words = text.trim() ? text.trim().split(/\s+/).length : 0

    this.countTarget.textContent = characters.toLocaleString()
    this.speedOutputTarget.textContent = `${speed.toFixed(2)}×`
    this.voiceNameTarget.textContent = voice
    this.voiceNoteTarget.textContent = this.voicesValue[voice] || ""
    if (this.hasVoiceRowNameTarget) {
      this.voiceRowNameTarget.textContent = voice
      this.voiceRowNoteTarget.textContent = `${this.voicesValue[voice] || ""} · play any voice under Change`
    }

    this.engineTarget.textContent = this.engineCardTargets.find((card) => card.dataset.key === key)?.dataset.label || "—"
    this.readVoiceTarget.textContent = voice ? voice[0].toUpperCase() + voice.slice(1) : "—"
    this.readSpeedTarget.textContent = `${speed.toFixed(2)}×`
    this.readLengthTarget.textContent = characters.toLocaleString()
    this.readDurationTarget.textContent = words ? `≈ ${this.clock(words / 150 * 60 / speed)}` : "—"

    const credits = Math.ceil(characters / 1000) * (this.pricesValue[key] || 0)
    const short = credits > this.balanceValue
    this.totalTarget.textContent = credits
    this.balanceTarget.textContent = short ? `You have ${this.balanceValue}. Not enough.` : `You have ${this.balanceValue} credits`
    this.balanceTarget.classList.toggle("text-red-300", short)
    this.generateTarget.disabled = short || characters === 0
  }

  // Picking a voice or an engine card closes its row, which now shows the choice.
  closeRow(event) {
    const row = event.target.closest("details")
    if (row && event.target.type === "radio") row.open = false
  }

  // Plays a voice's sample (pressing it again stops it) and picks that voice.
  play(event) {
    event.preventDefault()
    const button = event.currentTarget
    const playing = this.current === button
    this.stop()
    if (playing) return

    const radio = button.closest("label")?.querySelector("input[type=radio]")
    if (radio && !radio.checked) {
      radio.checked = true
      this.update()
    }
    this.audio = new Audio(button.dataset.src)
    this.current = button
    button.setAttribute("aria-pressed", "true")
    this.waveTarget.classList.add("is-playing")
    this.statusTarget.textContent = `Playing ${button.dataset.voice}`
    this.audio.addEventListener("ended", () => this.stop())
    this.audio.play().catch(() => this.stop())
  }

  stop() {
    this.audio?.pause()
    this.audio = null
    this.current?.setAttribute("aria-pressed", "false")
    this.current = null
    if (this.hasWaveTarget) this.waveTarget.classList.remove("is-playing")
    if (this.hasStatusTarget) this.statusTarget.textContent = "Ready"
  }

  clock(seconds) {
    const total = Math.max(1, Math.round(seconds))
    return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`
  }
}
