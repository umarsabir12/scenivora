import { Controller } from "@hotwired/stimulus"

// A row that scrolls sideways (the storyboard's scene strip): a fade with an arrow shows on each side
// that has more to see, and the arrow scrolls that way. The current item (aria-current) is scrolled
// into view on load, so scene 14's thumbnail isn't hidden past the edge.
export default class extends Controller {
  static targets = ["track", "left", "right"]

  connect() {
    const current = this.trackTarget.querySelector("[aria-current=true]")
    if (current) this.trackTarget.scrollLeft = current.offsetLeft - this.trackTarget.clientWidth / 2 + current.offsetWidth / 2
    this.update()
    this.observer = new ResizeObserver(() => this.update())
    this.observer.observe(this.trackTarget)
  }

  disconnect() {
    this.observer?.disconnect()
  }

  update() {
    const { scrollLeft, scrollWidth, clientWidth } = this.trackTarget
    this.leftTarget.hidden = scrollLeft <= 1
    this.rightTarget.hidden = scrollLeft + clientWidth >= scrollWidth - 1
  }

  left() {
    this.trackTarget.scrollBy({ left: -this.trackTarget.clientWidth * 0.8, behavior: "smooth" })
  }

  right() {
    this.trackTarget.scrollBy({ left: this.trackTarget.clientWidth * 0.8, behavior: "smooth" })
  }
}
