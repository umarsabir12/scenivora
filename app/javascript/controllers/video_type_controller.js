import { Controller } from "@hotwired/stimulus"

// The new-video form's type cards: picking a type picks the tone and AI look that suit it and shows
// an example brief for it. The user can still change the tone and look afterwards.
export default class extends Controller {
  static targets = ["prompt"]

  pick(event) {
    const { tone, look, placeholder } = event.target.dataset
    this.choose("tone", tone)
    this.choose("ai_look", look)
    if (placeholder) this.promptTarget.placeholder = placeholder
  }

  choose(field, value) {
    const input = this.element.querySelector(`input[type=radio][name='project[${field}]'][value='${value}']`)
    if (input && !input.checked) {
      input.checked = true
      input.dispatchEvent(new Event("change", { bubbles: true }))
    }
  }
}
