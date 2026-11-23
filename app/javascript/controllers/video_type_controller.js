import { Controller } from "@hotwired/stimulus"

// The new-video form's type cards and looks. Picking a type picks the AI look that suits it and shows
// an example brief for it. Picking a drawn look (or "Your own style") picks an AI image for every
// scene, and a photo or painted look real pictures first; "Your own style" also shows its text box.
// The user can still change the look and the pictures afterwards.
export default class extends Controller {
  static targets = ["prompt", "custom"]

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

  choose(field, value) {
    const input = this.element.querySelector(`input[type=radio][name='project[${field}]'][value='${value}']`)
    if (input && !input.checked) {
      input.checked = true
      input.dispatchEvent(new Event("change", { bubbles: true }))
    }
  }
}
