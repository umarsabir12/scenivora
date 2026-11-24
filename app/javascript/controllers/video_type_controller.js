import { Controller } from "@hotwired/stimulus"

// The New video and New Short form. Picking a type picks the AI look that suits it and shows an example
// brief for it as the idea's placeholder. Picking a drawn look (or "Your
// own style") picks an AI image for every scene, and a photo or painted look real pictures first;
// "Your own style" also shows its text box. The setup rows and the run panel follow the choices
// (summarize). The user can still change any of it; the page reads correctly without JavaScript.
export default class extends Controller {
  static targets = ["prompt", "custom", "format", "typeName", "typeTagline", "lengthName", "lengthNote", "lookThumb", "lookName",
                    "picturesNote", "voice", "narratorName", "hookName", "runScript", "runScenes", "runPictures", "runFinish"]
  static values = { types: Object, looks: Object, samples: Object, scenesPerMinute: Number }

  pick(event) {
    const { look, placeholder } = event.target.dataset
    this.choose("ai_look", look)
    if (placeholder) this.promptTarget.placeholder = placeholder
  }

  look(event) {
    if (event.target.name !== "project[ai_look]") return

    this.choose("image_mode", event.target.dataset.drawn === "true" ? "ai_all" : "real_first")
    const custom = event.target.value === "custom"
    this.customTarget.hidden = !custom
    if (custom) this.customTarget.querySelector("input")?.focus()
  }

  // Keeps the setup rows' summaries and the run panel in step with the form.
  summarize() {
    const type = this.typesValue[this.checked("video_type")] || {}
    // New Short is its own page, with no Length row (format "short").
    const short = this.formatTarget.value === "short"
    const minutes = short ? 1 : Number(this.checked("target_length_minutes")) || 0
    const lookKey = this.checked("ai_look")
    const look = this.looksValue[lookKey] || ""
    const everyScene = this.checked("image_mode") === "ai_all"
    const scenes = minutes * this.scenesPerMinuteValue
    const pictures = everyScene ? `Every scene drawn in ${look}` : `Real archive photos first; ${look} where none fits`

    this.typeNameTarget.textContent = type.name || ""
    this.typeTaglineTarget.textContent = type.tagline || ""
    if (this.hasLengthNameTarget) {
      this.lengthNameTarget.textContent = `${minutes} minutes`
      this.lengthNoteTarget.textContent = `About ${scenes} scenes`
    }
    this.lookNameTarget.textContent = look
    this.picturesNoteTarget.textContent = pictures
    const sample = this.samplesValue[lookKey]
    this.lookThumbTarget.hidden = !sample
    if (sample) this.lookThumbTarget.src = sample

    const matching = this.voiceTarget.querySelector("option[value='']")
    if (matching && type.voice) matching.textContent = `Match the type (${type.voice})`
    const voice = this.voiceTarget.value ? this.voiceTarget.selectedOptions[0].textContent.split(":")[0] : type.voice
    this.narratorNameTarget.textContent = this.voiceTarget.selectedOptions[0]?.textContent || ""
    this.hookNameTarget.textContent = this.element.querySelector("input[name='project[ai_hook]']:checked")?.dataset.name || "Off"

    this.runScriptTarget.textContent = `A ${(type.name || "video").toLowerCase()}, written only from the research`
    this.runScenesTarget.textContent = short ? "Vertical 9:16, about 50 seconds" : `About ${scenes} scenes`
    this.runPicturesTarget.textContent = pictures
    this.runFinishTarget.textContent = `Narrated by ${voice}, with music, rendered in 1080p`
  }

  checked(field) {
    return this.element.querySelector(`input[name='project[${field}]']:checked`)?.value
  }

  choose(field, value) {
    const input = this.element.querySelector(`input[type=radio][name='project[${field}]'][value='${value}']`)
    if (input && !input.checked) {
      input.checked = true
      input.dispatchEvent(new Event("change", { bubbles: true }))
    }
  }
}
