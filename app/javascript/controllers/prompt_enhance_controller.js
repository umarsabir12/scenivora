import { Controller } from "@hotwired/stimulus"

// AI Enhance on Video studio and on film shots: sends the shot description (with its length, shape
// and whether it starts from a picture: the Video studio form's fields, or the values a film shot
// gives) to the server, puts the rewritten version in its place, and keeps the user's own text for
// Undo. Either change is announced as typing, so a film shot's description saves itself. On a film
// shot it also sends the narration (which it can write the scene from) and the shot before.
export default class extends Controller {
  static targets = ["input", "button", "undo", "status", "narration"]
  static values = { url: String, duration: String, shape: String, picture: Boolean, previousScene: String }

  async enhance() {
    const prompt = this.inputTarget.value.trim()
    const narration = this.hasNarrationTarget ? this.narrationTarget.value.trim() : ""
    if (!prompt && !narration) return this.say(this.hasNarrationTarget ? "Write the narration or the scene first." : "Write your idea first, then enhance it.")

    const form = this.element.closest("form")
    const body = new FormData()
    body.append("prompt", prompt)
    body.append("narration", narration)
    body.append("previous_scene", this.previousSceneValue)
    body.append("duration", this.durationValue || form.querySelector("input[name='creation[options][duration]']:checked")?.value || "")
    body.append("shape", this.shapeValue || form.querySelector("input[name='creation[options][shape]']:checked")?.value || "")
    const picture = this.pictureValue || form.querySelector("input[name='creation[start_from]']") || form.querySelector("input[type=file]")?.files.length
    body.append("starts_from_picture", picture ? "true" : "false")

    this.buttonTarget.disabled = true
    this.say("Enhancing...")
    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: { "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content, Accept: "application/json" },
        body
      })
      const data = await response.json()
      if (!response.ok) return this.say(data.error || "AI Enhance failed. Your text is unchanged.")

      this.original = this.inputTarget.value
      this.inputTarget.value = data.prompt
      this.typed()
      this.undoTarget.hidden = false
      this.say("Enhanced. Edit it as you like, or undo.")
    } catch {
      this.say("AI Enhance failed. Your text is unchanged.")
    } finally {
      this.buttonTarget.disabled = false
    }
  }

  undo() {
    if (this.original === undefined) return

    this.inputTarget.value = this.original
    this.typed()
    this.original = undefined
    this.undoTarget.hidden = true
    this.say("")
  }

  typed() {
    this.inputTarget.dispatchEvent(new Event("input", { bubbles: true }))
  }

  say(message) {
    this.statusTarget.textContent = message
  }
}
