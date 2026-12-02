import { Controller } from "@hotwired/stimulus"

// The new-video form's estimate: the most the run can charge (an AI image for every scene of the
// chosen length, if no real picture fits any, a Short counted at its longest; and the opening clip
// every video has), against the user's balance.
export default class extends Controller {
  static targets = ["images", "imagesLabel", "total", "balance", "note", "submit"]
  static values = { image: Number, balance: Number, hook: Number, scenesPerMinute: Number, shortScenes: Number }

  connect() {
    this.update()
  }

  update() {
    // A Short decides its own length, up to 3 minutes: count it at its longest.
    const isShort = this.element.querySelector("input[name='project[video_format]']")?.value === "short"
    const limit = isShort ? this.shortScenesValue : Number(this.checked("target_length_minutes") || 0) * this.scenesPerMinuteValue

    const images = limit * this.imageValue
    const hook = this.hookValue
    const total = images + hook

    const everyScene = this.checked("image_mode") === "ai_all"
    this.imagesLabelTarget.textContent = everyScene ? `AI images, every scene (~${limit})` : `AI images, only for gaps (≤ ${limit})`
    this.imagesTarget.textContent = images || "—"
    this.totalTarget.textContent = total

    const short = total > this.balanceValue
    this.balanceTarget.textContent = `You have ${this.balanceValue}`
    this.balanceTarget.classList.toggle("text-amber-300", short)
    this.balanceTarget.classList.toggle("text-zinc-500", !short)
    // With an AI image for every scene the images are the video, not an extra: a balance that can't
    // pay for them would leave scenes with no picture, so the run doesn't start.
    const blocked = everyScene && images > this.balanceValue
    this.submitTarget.disabled = blocked
    this.noteTarget.classList.toggle("text-red-300", blocked)
    if (blocked) {
      this.noteTarget.textContent = `An AI image for every scene needs about ${images} credits and you have ${this.balanceValue}. Pick Real pictures first, a shorter length, or add credits.`
    } else if (short) {
      this.noteTarget.textContent = "More than your balance: extras are skipped when credits run out, and the storyboard says which."
    } else if (everyScene) {
      this.noteTarget.textContent = "Charged only for what's made: one AI image per scene, about 6 a minute. Failed items are refunded."
    } else {
      this.noteTarget.textContent = "Charged only for what's made: AI images only for scenes with no fitting real picture, usually far fewer than all. Failed items are refunded."
    }

  }

  checked(field) {
    return this.element.querySelector(`input[name='project[${field}]']:checked`)?.value
  }
}
