import { Controller } from "@hotwired/stimulus"

// The landing page's Real output tabs, played like a live run: the brief types in, the chips pop in,
// then the script's opening types out with a cursor. When it's written, a bar under the tab fills and
// the next example starts, while the section is on screen, until the visitor picks a tab themselves.
//
// Typing never changes what the page says: each line keeps its full text, with the part not yet
// typed made transparent, so screen readers, search engines and the layout always get all of it.
// The tabs work without this controller, and with reduced motion nothing animates.
export default class extends Controller {
  static values = { hold: { type: Number, default: 4500 }, briefSpeed: { type: Number, default: 22 }, scriptSpeed: { type: Number, default: 11 } }

  connect() {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return

    this.radios = [ ...this.element.querySelectorAll("input[type=radio]") ]
    this.element.style.setProperty("--hold", `${this.holdValue}ms`)
    this.observer = new IntersectionObserver(([ entry ]) => {
      this.visible = entry.isIntersecting
      if (this.visible && !this.played) this.play()
    }, { threshold: 0.35 })
    this.observer.observe(this.element)
  }

  disconnect() {
    this.cancel()
    this.observer?.disconnect()
  }

  // A tab picked by the visitor plays once and stays; the tour stops.
  pick(event) {
    if (!event.isTrusted || event.target.type !== "radio") return
    this.manual = true
    this.play()
  }

  play() {
    this.cancel()
    this.played = true
    const article = this.element.querySelector(`[data-example="${this.current().value}"]`)
    if (!article) return

    const run = this.run = {}
    article.classList.remove("is-playing")
    void article.offsetWidth // restart the CSS animations (chips, picture)
    article.classList.add("is-playing")
    this.element.classList.remove("is-holding")
    this.dipGlow()

    const lines = [ [ article.querySelector(".ex-sentence"), this.briefSpeedValue ],
                    ...[ ...article.querySelectorAll(".ex-script p:not(.note)") ].map((p) => [ p, this.scriptSpeedValue ]) ]
    lines.forEach(([ line ]) => this.prepare(line))
    article.classList.add("is-typing")

    const typeLine = (index) => {
      if (run !== this.run) return
      if (index >= lines.length) return this.written(article, run)
      const [ line, speed ] = lines[index]
      this.type(line, speed, run, () => this.later(run, () => typeLine(index + 1), index === 0 ? 450 : 220))
    }
    this.later(run, () => typeLine(0), 300)
  }

  // Splits a line into a typed part and a transparent rest, keeping the whole text in place.
  prepare(line) {
    const text = line.dataset.text ??= line.textContent
    line.classList.remove("is-current")
    line.replaceChildren(Object.assign(document.createElement("span"), { className: "typed" }),
                         Object.assign(document.createElement("span"), { className: "untyped", textContent: text }))
  }

  type(line, speed, run, done) {
    const typed = line.querySelector(".typed")
    const rest = line.querySelector(".untyped")
    const text = line.dataset.text
    line.classList.add("is-current")
    let count = 0
    const step = () => {
      if (run !== this.run) return
      count = Math.min(text.length, count + 2)
      typed.textContent = text.slice(0, count)
      rest.textContent = text.slice(count)
      if (count < text.length) return this.later(run, step, speed * 2)
      line.classList.remove("is-current")
      done()
    }
    step()
  }

  written(article, run) {
    article.classList.remove("is-typing")
    if (this.manual) return

    this.element.classList.add("is-holding")
    this.later(run, () => {
      if (!this.visible) return (this.played = false) // play again when the section comes back
      const next = (this.radios.indexOf(this.current()) + 1) % this.radios.length
      this.radios[next].checked = true
      this.play()
    }, this.holdValue)
  }

  // The section's background glow takes the new example's colour: dim it briefly so it fades across.
  dipGlow() {
    const section = this.element.closest("section")
    section?.classList.add("is-switching")
    setTimeout(() => section?.classList.remove("is-switching"), 260)
  }

  current() {
    return this.radios.find((radio) => radio.checked) || this.radios[0]
  }

  later(run, callback, ms) {
    run.timer = setTimeout(callback, ms)
  }

  cancel() {
    if (this.run) clearTimeout(this.run.timer)
    this.run = null
  }
}
