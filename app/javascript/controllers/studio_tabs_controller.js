import { Controller } from "@hotwired/stimulus"

// Video studio's Single clip / Film / Film Agent tabs. The address keeps the tab (#films), so a link or a reload
// opens the same one, and the film page's "Your films" link lands on it.
export default class extends Controller {
  static targets = ["tab", "panel"]

  connect() {
    this.select(window.location.hash.slice(1) || this.panelTargets[0].id)
  }

  show(event) {
    const id = event.currentTarget.getAttribute("aria-controls")
    this.select(id)
    history.replaceState(history.state, "", id === this.panelTargets[0].id ? window.location.pathname + window.location.search : `#${id}`)
  }

  select(id) {
    if (!this.panelTargets.some((panel) => panel.id === id)) return

    this.panelTargets.forEach((panel) => { panel.hidden = panel.id !== id })
    this.tabTargets.forEach((tab) => tab.setAttribute("aria-selected", tab.getAttribute("aria-controls") === id))
  }
}
