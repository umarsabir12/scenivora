import { Controller } from "@hotwired/stimulus"

// A pop-up message (shared/toast): fades after a few seconds unless it's an alert, which stays until
// closed. One with a key is remembered once closed or faded, so a page refresh doesn't show it again.
export default class extends Controller {
  static values = { stay: Boolean, key: String }
  static SECONDS = 6

  connect() {
    if (this.keyValue && this.seen()) return this.element.remove()
    if (!this.stayValue) this.timer = setTimeout(() => this.dismiss(), this.constructor.SECONDS * 1000)
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  dismiss() {
    clearTimeout(this.timer)
    this.remember()
    this.element.classList.add("opacity-0", "translate-x-2")
    setTimeout(() => this.element.remove(), 300)
  }

  seen() {
    try { return localStorage.getItem(`toast:${this.keyValue}`) === "1" } catch { return false }
  }

  remember() {
    if (!this.keyValue) return
    try { localStorage.setItem(`toast:${this.keyValue}`, "1") } catch { /* private mode: it shows again */ }
  }
}
