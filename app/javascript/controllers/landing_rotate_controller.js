import { Controller } from "@hotwired/stimulus"

// The landing hero's last word, cycling through the kinds of video ("Get a finished countdown.").
// The page renders "video", which stays for screen readers and with reduced motion.
export default class extends Controller {
  static targets = ["word"]
  static values = { words: Array, interval: { type: Number, default: 2200 } }

  connect() {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return

    this.index = 0
    this.timer = setInterval(() => this.next(), this.intervalValue)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  next() {
    this.index = (this.index + 1) % this.wordsValue.length
    const word = this.wordTarget
    word.classList.remove("is-in")
    void word.offsetWidth // restart the animation
    word.textContent = this.wordsValue[this.index]
    word.classList.add("is-in")
  }
}
