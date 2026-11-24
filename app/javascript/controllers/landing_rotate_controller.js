import { Controller } from "@hotwired/stimulus"

// The landing hero's last word, cycling through the kinds of video ("Get a finished countdown.").
// The page renders "video", which stays for screen readers and with reduced motion. A word too wide
// for the heading is shrunk to fit on its line, so the hero never changes height.
export default class extends Controller {
  static targets = ["word"]
  static values = { words: Array, interval: { type: Number, default: 2200 } }

  connect() {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return

    this.index = 0
    this.timer = setInterval(() => this.next(), this.intervalValue)
    this.refit = () => this.fit()
    window.addEventListener("resize", this.refit)
  }

  disconnect() {
    clearInterval(this.timer)
    window.removeEventListener("resize", this.refit)
  }

  next() {
    this.index = (this.index + 1) % this.wordsValue.length
    const word = this.wordTarget
    word.classList.remove("is-in")
    void word.offsetWidth // restart the animation
    word.textContent = this.wordsValue[this.index]
    this.fit()
    word.classList.add("is-in")
  }

  // Scales the word (with its full stop) down to the heading's width; 1em when it fits.
  fit() {
    const line = this.wordTarget.parentElement
    line.style.fontSize = ""
    const room = this.element.clientWidth
    const width = line.scrollWidth
    if (width > room) line.style.fontSize = `${Math.floor((room / width) * 100) / 100}em`
  }
}
