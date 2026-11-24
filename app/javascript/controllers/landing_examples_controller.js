import { Controller } from "@hotwired/stimulus"

// The landing page's Real output tabs: moves to the next example every few seconds while the section
// is on screen, until the visitor picks a tab themselves. The tabs work without it.
export default class extends Controller {
  static values = { interval: { type: Number, default: 7000 } }

  connect() {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return

    this.radios = [ ...this.element.querySelectorAll("input[type=radio]") ]
    this.observer = new IntersectionObserver(([ entry ]) => entry.isIntersecting ? this.start() : this.stop(), { threshold: 0.4 })
    this.observer.observe(this.element)
  }

  disconnect() {
    this.stop()
    this.observer?.disconnect()
  }

  // A tab the visitor picked stays put.
  pick(event) {
    if (!event.isTrusted) return
    this.stopped = true
    this.stop()
  }

  start() {
    if (this.stopped || this.timer) return
    this.timer = setInterval(() => {
      const current = this.radios.findIndex((radio) => radio.checked)
      this.radios[(current + 1) % this.radios.length].checked = true
    }, this.intervalValue)
  }

  stop() {
    clearInterval(this.timer)
    this.timer = null
  }
}
