import { Controller } from "@hotwired/stimulus"

// Create video's monitor: as the form changes, it reshapes the preview frame, shows the start
// picture (or the look's sample), reads back the settings, and works out the cost (seconds times
// the engine's credits per second at the chosen quality). Generate is disabled when the balance
// can't cover it; the server checks again.
export default class extends Controller {
  static targets = ["model", "frame", "picture", "caption", "timecode", "engine", "look", "format", "length", "sound",
                    "total", "balance", "generate", "fileName"]
  static values = { rates: Object, looks: Object, samples: Object, balance: Number }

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
    const shape = this.constructor.SHAPES[this.option("shape")] || this.constructor.SHAPES.landscape
    const look = this.option("style")
    const quality = this.option("resolution") || ""
    const seconds = Number(this.option("duration") || 0)
    const sound = this.element.querySelector("input[type=checkbox][name='creation[options][sound]']")?.checked

    this.frameTarget.style.aspectRatio = shape.ratio
    this.frameTarget.style.width = shape.width
    this.showPicture(this.uploadUrl || this.pictureTarget.dataset.startUrl || this.samplesValue[look])
    this.captionTarget.textContent = this.looksValue[look] || ""
    this.timecodeTarget.textContent = `00:00:${String(seconds).padStart(2, "0")}:00`

    this.engineTarget.textContent = this.modelTarget.selectedOptions[0]?.text || "—"
    this.lookTarget.textContent = this.looksValue[look] || "—"
    this.formatTarget.textContent = `${shape.label} · ${quality}`
    this.lengthTarget.textContent = `${seconds} s`
    this.soundTarget.textContent = sound ? "On" : "Off"

    const credits = seconds * ((this.ratesValue[this.modelTarget.value] || {})[quality] || 0)
    const short = credits > this.balanceValue
    this.totalTarget.textContent = credits
    this.balanceTarget.textContent = short ? `You have ${this.balanceValue}. Not enough.` : `You have ${this.balanceValue} credits`
    this.balanceTarget.classList.toggle("text-red-300", short)
    this.generateTarget.disabled = short
  }

  // A picture chosen from the computer shows in the monitor straight away.
  pick(event) {
    const file = event.target.files[0]
    if (this.uploadUrl) URL.revokeObjectURL(this.uploadUrl)
    this.uploadUrl = file ? URL.createObjectURL(file) : null
    if (this.hasFileNameTarget) this.fileNameTarget.textContent = file ? file.name : "Drop in a picture to animate"
    this.update()
  }

  option(name) {
    return this.element.querySelector(`input[name='creation[options][${name}]']:checked`)?.value
  }

  showPicture(url) {
    this.pictureTarget.hidden = !url
    if (url && this.pictureTarget.getAttribute("src") !== url) this.pictureTarget.src = url
  }
}
