import { Controller } from "@hotwired/stimulus"

// The clips under the landing hero: they play, muted and looping, only while on screen, and not at all
// with reduced motion (their posters show instead).
export default class extends Controller {
  static targets = ["video"]

  connect() {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return

    this.observer = new IntersectionObserver((entries) => {
      entries.forEach(({ target, isIntersecting }) => isIntersecting ? target.play().catch(() => {}) : target.pause())
    }, { threshold: 0.25 })
    this.videoTargets.forEach((video) => this.observer.observe(video))
  }

  disconnect() {
    this.observer?.disconnect()
  }
}
