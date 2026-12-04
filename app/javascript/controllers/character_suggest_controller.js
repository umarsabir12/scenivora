import { Controller } from "@hotwired/stimulus"

// "Suggest with AI" on the Characters page: sends the name (and whatever the user already wrote) to the
// server, puts the suggested description in its place, and keeps the user's own text for Undo.
export default class extends Controller {
  static targets = ["name", "input", "button", "undo", "status"]
  static values = { url: String }

  async suggest() {
    const name = this.nameTarget.value.trim()
    const description = this.inputTarget.value.trim()
    if (!name && !description) return this.say("Type a name first.")

    const body = new FormData()
    body.append("name", name)
    body.append("description", description)

    this.buttonTarget.disabled = true
    this.say("Writing...")
    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: { "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content, Accept: "application/json" },
        body
      })
      const data = await response.json()
      if (!response.ok) return this.say(data.error || "Suggest failed. Your text is unchanged.")

      this.original = this.inputTarget.value
      this.inputTarget.value = data.description
      this.undoTarget.hidden = false
      this.say("Edit it as you like, or undo.")
    } catch {
      this.say("Suggest failed. Your text is unchanged.")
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
