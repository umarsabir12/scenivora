import { Controller } from "@hotwired/stimulus"

// One shot card on a Video studio film: the description's quick words (Wide, Push-in, Dawn...) add
// their phrase to the description, a changed engine, length or start picture saves straight away,
// and the take buttons (T1, T2...) switch which take the player shows.
export default class extends Controller {
  static targets = ["prompt", "takeButton", "takePanel"]

  add(event) {
    const phrase = event.currentTarget.dataset.phrase
    const text = this.promptTarget.value.trim()
    this.promptTarget.value = text ? `${text.replace(/[.,;]$/, "")}, ${phrase}` : phrase.charAt(0).toUpperCase() + phrase.slice(1)
    this.promptTarget.focus()
  }

  // A changed engine, length or start picture saves straight away.
  submit(event) {
    const field = event.target
    if (field.type === "file" && !field.files.length) return
    field.form.requestSubmit()
  }

  show(event) {
    const index = event.currentTarget.dataset.index
    this.takePanelTargets.forEach((panel) => {
      panel.hidden = panel.dataset.index !== index
      if (panel.hidden) panel.querySelector("video")?.pause()
    })
    this.takeButtonTargets.forEach((button) => button.setAttribute("aria-pressed", button.dataset.index === index))
  }
}
