import { Controller } from "@hotwired/stimulus"

// Video studio's Film Agent tab: keeps the quality, shape and sound choices to what the picked engine
// offers, and the estimate in step with the form, by the same sums as Film.agent_estimate. Start is
// off when the balance doesn't cover it. At most four characters can be ticked.
export default class extends Controller {
  static targets = ["quality", "shape", "sound", "character", "clips", "tests", "pictures", "voice", "total", "short", "start"]
  static values = { engines: Object, balance: Number, draftRate: Number, picture: Number, speech: Number, wordsPerSecond: Number }

  connect() {
    this.update()
  }

  update() {
    const engine = this.enginesValue[this.value("model_key")]
    if (!engine) return

    this.fitQuality(engine)
    this.fitShape(engine)
    this.soundTarget.disabled = !engine.audio
    if (!engine.audio) this.soundTarget.checked = false

    const seconds = Number(this.value("seconds")) || 0
    const quality = this.qualityTarget.value
    const rates = engine.audio && this.soundTarget.checked && engine.sound_rates[quality] ? engine.sound_rates : engine.rates
    const clips = seconds * (rates[quality] || 0)
    const tests = this.checked("test_first") ? seconds * this.draftRateValue : 0
    const pictures = Math.ceil(seconds / 30) * this.pictureValue
    const characters = Math.round(seconds * this.wordsPerSecondValue * 6)
    const voice = Math.ceil(characters / 1000) * this.speechValue
    const total = clips + tests + pictures + voice

    this.clipsTarget.textContent = clips
    this.testsTarget.textContent = tests
    this.picturesTarget.textContent = pictures
    this.voiceTarget.textContent = voice
    this.totalTarget.textContent = total
    const short = total > this.balanceValue
    this.shortTarget.classList.toggle("hidden", !short)
    this.startTarget.disabled = short
  }

  limitCharacters(event) {
    if (this.characterTargets.filter((box) => box.checked).length > 4) event.target.checked = false
  }

  // The engine's qualities, keeping the one picked when it offers it, else the nearest above.
  fitQuality(engine) {
    const picked = this.qualityTarget.value
    const keep = engine.qualities.includes(picked) ? picked
      : (engine.qualities.find((quality) => parseInt(quality) >= parseInt(picked)) || engine.qualities[engine.qualities.length - 1])
    this.qualityTarget.replaceChildren(...engine.qualities.map((quality) => new Option(quality, quality, false, quality === keep)))
  }

  fitShape(engine) {
    Array.from(this.shapeTarget.options).forEach((option) => { option.disabled = !engine.shapes.includes(option.value) })
    if (this.shapeTarget.selectedOptions[0]?.disabled) this.shapeTarget.value = engine.shapes[0]
  }

  value(name) {
    return this.element.querySelector(`[name="film_agent[${name}]"]:checked`)?.value
  }

  checked(name) {
    return this.element.querySelector(`input[type=checkbox][name="film_agent[${name}]"]`)?.checked
  }
}
