import { Controller } from "@hotwired/stimulus"

// Small panels that open from a chip (<details data-popover>): opening one closes the others, and a
// click outside or Escape closes them all.
export default class extends Controller {
  connect() {
    this.outside = this.outside.bind(this)
    this.toggled = this.toggled.bind(this)
    this.escape = this.escape.bind(this)
    document.addEventListener("click", this.outside)
    document.addEventListener("keydown", this.escape)
    this.element.addEventListener("toggle", this.toggled, true)
  }

  disconnect() {
    document.removeEventListener("click", this.outside)
    document.removeEventListener("keydown", this.escape)
    this.element.removeEventListener("toggle", this.toggled, true)
  }

  toggled(event) {
    const opened = event.target
    if (!opened.matches?.("details[data-popover]") || !opened.open) return

    this.panels().forEach((panel) => { if (panel !== opened && !panel.contains(opened)) panel.open = false })
  }

  outside(event) {
    this.panels().forEach((panel) => { if (panel.open && !panel.contains(event.target)) panel.open = false })
  }

  escape(event) {
    if (event.key === "Escape") this.panels().forEach((panel) => { panel.open = false })
  }

  panels() {
    return [ ...this.element.querySelectorAll("details[data-popover]") ]
  }
}
