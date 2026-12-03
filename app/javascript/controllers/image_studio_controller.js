import { Controller } from "@hotwired/stimulus"

// Image studio's form and monitor: as the form changes, the Look row (and the Engine row, when there
// are several engines) shows what's picked, and the monitor reshapes the preview frame, shows the look's
// sample, reads back the settings, and shows the engine's price per image. Generate is disabled
// when the balance can't cover it; the server checks again.
export default class extends Controller {
  static targets = ["engineCard", "frame", "picture", "caption", "pixels", "engine", "look", "shape", "total", "balance", "generate",
                    "lookName", "lookThumb", "engineName"]
  static values = { prices: Object, looks: Object, samples: Object, balance: Number }

  static SHAPES = {
    "1536x1024": { ratio: "3 / 2", width: "100%", label: "Landscape · 3:2" },
    "1024x1536": { ratio: "2 / 3", width: "46%", label: "Portrait · 2:3" },
    "1024x1024": { ratio: "1 / 1", width: "68%", label: "Square · 1:1" },
    "1536x864": { ratio: "16 / 9", width: "100%", label: "YouTube thumbnail · 16:9" }
  }

  connect() {
    this.update()
  }

  update() {
    const key = this.element.querySelector("input[name='creation[model_key]']:checked")?.value
    const look = this.option("style")
    const size = this.option("size")
    const shape = this.constructor.SHAPES[size] || this.constructor.SHAPES["1536x1024"]

    this.frameTarget.style.aspectRatio = shape.ratio
    this.frameTarget.style.width = shape.width
    const sample = this.samplesValue[look]
    this.pictureTarget.hidden = !sample
    if (sample && this.pictureTarget.getAttribute("src") !== sample) this.pictureTarget.src = sample
    this.captionTarget.textContent = this.looksValue[look] || ""
    this.pixelsTarget.textContent = (size || "").replace("x", " × ")

    const label = this.engineCardTargets.find((card) => card.dataset.key === key)?.dataset.label || "—"
    this.engineTarget.textContent = label
    if (this.hasEngineNameTarget) this.engineNameTarget.textContent = label
    if (this.hasLookNameTarget) this.lookNameTarget.textContent = this.looksValue[look] || "—"
    if (this.hasLookThumbTarget && sample) this.lookThumbTarget.src = sample
    this.lookTarget.textContent = this.looksValue[look] || "—"
    this.shapeTarget.textContent = shape.label

    const credits = this.pricesValue[key] || 0
    const short = credits > this.balanceValue
    this.totalTarget.textContent = credits
    this.balanceTarget.textContent = short ? `You have ${this.balanceValue}. Not enough.` : `You have ${this.balanceValue} credits`
    this.balanceTarget.classList.toggle("text-red-300", short)
    this.generateTarget.disabled = short
  }

  // Picking a look or an engine card closes its row, which now shows the choice.
  closeRow(event) {
    const row = event.target.closest("details")
    if (row && event.target.type === "radio") row.open = false
  }

  option(name) {
    return this.element.querySelector(`input[name='creation[options][${name}]']:checked`)?.value
  }
}
