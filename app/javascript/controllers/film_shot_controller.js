import { Controller } from "@hotwired/stimulus"

// One shot card on a Video studio film: the narration shows how long it takes to say (and warns when
// it runs past the clip), the scene's quick words (Wide, Push-in, Dawn...) add their phrase to the
// scene, a changed engine, length or start picture saves straight away, and the take buttons (T1,
// T2...) switch which take the player shows. Narration and scene save themselves (film-autosave), so
// the scene's buttons (start picture, test clip, final take) unlock as soon as it's typed, unless
// something else holds them (data-held: waiting on the shot before, a take being made, credits).
export default class extends Controller {
  static targets = ["prompt", "takeButton", "takePanel", "needsPrompt", "hint", "status", "saveButton", "narration", "spoken"]
  static values = { wordsPerMinute: Number, duration: Number, durations: Array }

  connect() {
    if (this.hasSaveButtonTarget) this.saveButtonTarget.hidden = true
  }

  add(event) {
    const phrase = event.currentTarget.dataset.phrase
    const text = this.promptTarget.value.trim()
    this.promptTarget.value = text ? `${text.replace(/[.,;]$/, "")}, ${phrase}` : phrase.charAt(0).toUpperCase() + phrase.slice(1)
    this.promptTarget.focus()
    this.promptTarget.dispatchEvent(new Event("input", { bubbles: true }))
  }

  typed() {
    const described = this.promptTarget.value.trim().length > 0
    this.needsPromptTargets.forEach((button) => { button.disabled = !described || button.dataset.held === "true" })
    if (this.hasHintTarget && described && this.hintTarget.textContent.trim() === "Describe the scene first.") {
      this.hintTarget.textContent = this.hintTarget.dataset.readyText
    }
  }

  // The narration's spoken length, and a warning when it runs past the clip.
  narrated() {
    if (!this.hasSpokenTarget) return

    const words = this.narrationTarget.value.trim().split(/\s+/).filter(Boolean).length
    const seconds = Math.ceil(words * 60 / this.wordsPerMinuteValue)
    const longer = seconds > this.durationValue
    const fits = this.durationsValue.find((length) => length >= seconds)
    const advice = fits ? `Pick ${fits} s under Length.` : `Split it across two shots (the longest clip is ${Math.max(...this.durationsValue)} s).`
    this.spokenTarget.textContent = words === 0 ? "" : longer
      ? `~${seconds} s spoken: longer than the ${this.durationValue} s clip. ${advice}`
      : `~${seconds} s spoken`
    this.spokenTarget.classList.toggle("text-amber-300", longer)
    this.spokenTarget.classList.toggle("text-zinc-500", !longer)
  }

  saveState(event) {
    if (!this.hasStatusTarget) return
    const { state } = event.detail
    this.statusTarget.textContent = { saving: "Saving…", saved: "Saved", failed: "Not saved: check your connection" }[state] || ""
    this.statusTarget.classList.toggle("text-red-300", state === "failed")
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
