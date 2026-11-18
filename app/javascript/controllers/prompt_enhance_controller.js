import { Controller } from "@hotwired/stimulus"

// AI Enhance on Create video: sends the shot description (with the form's length, shape and whether
// it starts from a picture) to the server, puts the rewritten version in its place, and keeps the
// user's own text for Undo.
export default class extends Controller {
  static targets = ["input", "button", "undo", "status"]
  static values = { url: String }

  async enhance() {
    const prompt = this.inputTarget.value.trim()
    if (!prompt) return this.say("Write your idea first, then enhance it.")

    const form = this.element.closest("form")
    const body = new FormData()
    body.append("prompt", prompt)
    body.append("duration", form.querySelector("input[name='creation[options][duration]']:checked")?.value || "")
    body.append("shape", form.querySelector("input[name='creation[options][shape]']:checked")?.value || "")
    const picture = form.querySelector("input[name='creation[start_from]']") || form.querySelector("input[type=file]")?.files.length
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
    this.original = undefined
    this.undoTarget.hidden = true
    this.say("")
  }

  say(message) {
    this.statusTarget.textContent = message
  }
}
