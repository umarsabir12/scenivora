import { Controller } from "@hotwired/stimulus"

// Video studio's form, engine cards and monitor: as the form changes, the Look and Engine rows show
// what's picked (and close once a card is picked), each engine card shows what it would
// cost for the length and quality picked (or the nearest it offers), the form offers only the
// lengths, qualities, shapes and sound switch the chosen engine supports, the monitor reshapes its frame, shows the start picture (or the
// look's sample), reads back the settings, and works out the cost (seconds times the engine's
// credits per second at the chosen quality). Generate is disabled when the balance can't cover it;
// the server checks again.
export default class extends Controller {
  static targets = ["engineCard", "breakdown", "frame", "picture", "caption", "timecode", "engine", "look", "format", "length", "sound",
                    "total", "balance", "generate", "fileName", "durationChoice", "qualityChoice", "shapeChoice", "soundSwitch", "soundNote",
                    "engineName", "engineTagline", "enginePrice", "lookName", "lookThumb"]
  static values = { engines: Object, looks: Object, samples: Object, balance: Number }

  static SHAPES = {
    landscape: { ratio: "16 / 9", width: "100%", label: "16:9" },
    portrait: { ratio: "9 / 16", width: "36%", label: "9:16" },
    square: { ratio: "1 / 1", width: "64%", label: "1:1" }
  }

  connect() {
    this.update()
  }

  disconnect() {
    if (this.uploadUrl) URL.revokeObjectURL(this.uploadUrl)
  }

  update() {
    const soundOn = this.soundSwitchTarget.checked
    this.priceEngines(Number(this.option("duration") || 0), this.option("resolution") || "", soundOn)
    const key = this.element.querySelector("input[name='creation[model_key]']:checked")?.value
    const engine = this.enginesValue[key] || { rates: {}, sound_rates: {}, durations: [], qualities: [], shapes: [], audio: false }
    this.offer(this.durationChoiceTargets, engine.durations.map(String))
    this.offer(this.qualityChoiceTargets, engine.qualities)
    this.offer(this.shapeChoiceTargets, engine.shapes, { first: true })
    this.soundSwitchTarget.disabled = !engine.audio
    const soundCosts = Object.keys(engine.sound_rates || {}).length > 0
    this.soundNoteTarget.textContent = !engine.audio ? "This engine makes clips without sound."
      : soundCosts ? "Effects and ambience made with the clip. Sound costs extra on this engine."
      : "Effects and ambience made with the clip, at no extra cost."

    const shape = this.constructor.SHAPES[this.option("shape")] || this.constructor.SHAPES.landscape
    const look = this.option("style")
    const quality = this.option("resolution") || ""
    const seconds = Number(this.option("duration") || 0)
    const sound = engine.audio && this.soundSwitchTarget.checked

    this.frameTarget.style.aspectRatio = shape.ratio
    this.frameTarget.style.width = shape.width
    this.showPicture(this.uploadUrl || this.pictureTarget.dataset.startUrl || this.samplesValue[look])
    this.captionTarget.textContent = this.looksValue[look] || ""
    this.timecodeTarget.textContent = `00:00:${String(seconds).padStart(2, "0")}:00`

    const card = this.engineCardTargets.find((entry) => entry.dataset.key === key)
    this.engineTarget.textContent = card?.dataset.label || "—"
    if (this.hasEngineNameTarget) {
      this.engineNameTarget.textContent = card?.dataset.label || "—"
      this.engineTaglineTarget.textContent = card?.dataset.tagline || ""
    }
    if (this.hasLookNameTarget) {
      this.lookNameTarget.textContent = this.looksValue[look] || "—"
      if (this.samplesValue[look]) this.lookThumbTarget.src = this.samplesValue[look]
    }
    this.lookTarget.textContent = this.looksValue[look] || "—"
    this.formatTarget.textContent = `${shape.label} · ${quality}`
    this.lengthTarget.textContent = `${seconds} s`
    this.soundTarget.textContent = engine.audio ? (sound ? "On" : "Off") : "—"

    const rate = this.rateFor(engine, quality, sound)
    const credits = seconds * rate
    this.breakdownTarget.textContent = `${seconds} s × ${rate} credits/s at ${quality}`
    const short = credits > this.balanceValue
    this.totalTarget.textContent = credits
    if (this.hasEnginePriceTarget) this.enginePriceTarget.textContent = credits
    this.balanceTarget.textContent = short ? `You have ${this.balanceValue}. Not enough.` : `You have ${this.balanceValue} credits`
    this.balanceTarget.classList.toggle("text-red-300", short)
    this.generateTarget.disabled = short
  }

  // Picking a look or an engine card closes its row, which now shows the choice.
  closeRow(event) {
    const row = event.target.closest("details")
    if (row && event.target.type === "radio") row.open = false
  }

  // A picture chosen from the computer shows in the monitor straight away.
  pick(event) {
    const file = event.target.files[0]
    if (this.uploadUrl) URL.revokeObjectURL(this.uploadUrl)
    this.uploadUrl = file ? URL.createObjectURL(file) : null
    if (this.hasFileNameTarget) this.fileNameTarget.textContent = file ? file.name : "Drop in a picture to animate"
    this.update()
  }

  // Credits a second at a quality: the with-sound rate when the engine charges more for sound and
  // it's on (CreationModels.credits_for does the same on the server).
  rateFor(engine, quality, sound) {
    const withSound = sound && engine.audio && (engine.sound_rates || {})[quality]
    return withSound || engine.rates[quality] || 0
  }

  // Each engine card's price for the length and quality picked, or the nearest it offers.
  priceEngines(seconds, quality, sound) {
    this.engineCardTargets.forEach((card) => {
      const engine = this.enginesValue[card.dataset.key]
      if (!engine) return

      const length = engine.durations.find((value) => value >= seconds) ?? Math.max(...engine.durations)
      const fits = engine.qualities.includes(quality) ? quality
        : engine.qualities.find((value) => parseInt(value) >= parseInt(quality)) ?? engine.qualities.at(-1)
      const rate = this.rateFor(engine, fits, sound)
      card.querySelector("[data-price]").textContent = length * rate
      card.querySelector("[data-rate]").textContent = `${rate}/s at ${fits}${length < seconds ? ` · ${length} s max` : ""}`
    })
  }

  // Shows only the choices the engine supports. If the picked one isn't, the nearest one that is
  // (the first larger, else the largest) is picked instead; with first, the first one offered
  // (shapes: landscape when square isn't made).
  offer(choices, supported, { first = false } = {}) {
    choices.forEach((choice) => { choice.hidden = !supported.includes(choice.dataset.value) })
    const picked = choices.find((choice) => choice.querySelector("input").checked)
    if (picked && !picked.hidden) return

    const visible = choices.filter((choice) => !choice.hidden)
    if (first && visible[0]) return (visible[0].querySelector("input").checked = true)
    const value = parseFloat(picked?.dataset.value || 0)
    const next = visible.find((choice) => parseFloat(choice.dataset.value) >= value) || visible.at(-1)
    if (next) next.querySelector("input").checked = true
  }

  option(name) {
    return this.element.querySelector(`input[name='creation[options][${name}]']:checked`)?.value
  }

  showPicture(url) {
    this.pictureTarget.hidden = !url
    if (url && this.pictureTarget.getAttribute("src") !== url) this.pictureTarget.src = url
  }
}
