import { Controller } from "@hotwired/stimulus"

// The film page's filmstrip: drag a shot to a new place, and the new order is saved (a JSON POST of
// the shots' ids). The shot numbers follow on the next refresh.
export default class extends Controller {
  static targets = ["list"]
  static values = { url: String }

  start(event) {
    this.dragged = event.currentTarget
    event.dataTransfer.effectAllowed = "move"
    event.dataTransfer.setData("text/plain", this.dragged.dataset.id)
    this.dragged.classList.add("opacity-40")
  }

  over(event) {
    const target = event.currentTarget
    if (!this.dragged || target === this.dragged) return

    event.preventDefault()
    const after = event.clientX > target.getBoundingClientRect().left + target.offsetWidth / 2
    target.parentNode.insertBefore(this.dragged, after ? target.nextSibling : target)
  }

  drop(event) {
    event.preventDefault()
  }

  finish() {
    if (!this.dragged) return

    this.dragged.classList.remove("opacity-40")
    this.dragged = null
    const ids = [ ...this.listTarget.querySelectorAll("li[data-id]") ].map((item) => item.dataset.id)
    fetch(this.urlValue, {
      method: "POST",
      headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content },
      body: JSON.stringify({ ids })
    }).then(() => window.Turbo?.visit(window.location.href, { action: "replace" }))
  }
}
