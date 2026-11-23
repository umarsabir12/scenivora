import { Controller } from "@hotwired/stimulus"

// The new-video form's estimate: the most the run can charge (an AI image for every scene of the
// chosen length, if no real picture fits any; the AI video hook on its engine; the AI thumbnail),
// against the user's balance. It also shows the hook's look only when a hook engine is picked, with
// a sample of that look, and warns when it's realistic enough to need YouTube's synthetic-content label.
export default class extends Controller {
  static targets = ["images", "imagesLabel", "hook", "thumbnail", "total", "balance", "note", "hookLook", "hookWarning", "hookOptions", "hookSample"]
  static values = { image: Number, balance: Number, hooks: Object, scenesPerMinute: Number }

  static PHOTO_LOOKS = ["photo", "cinematic", "vintage"]

  connect() {
    this.update()
  }

  update() {
    const limit = Number(this.checked("target_length_minutes") || 0) * this.scenesPerMinuteValue
    const hookKey = this.checked("ai_hook") || ""
    const thumbnail = this.element.querySelector("input[type=checkbox][name='project[ai_thumbnail]']")?.checked

    const images = limit * this.imageValue
    const hook = this.hooksValue[hookKey] || 0
    const cover = thumbnail ? this.imageValue : 0
    const total = images + hook + cover

    const everyScene = this.checked("image_mode") === "ai_all"
    this.imagesLabelTarget.textContent = everyScene ? `AI images, every scene (~${limit})` : `AI images, only for gaps (≤ ${limit})`
    this.imagesTarget.textContent = images || "—"
    this.hookTarget.textContent = hook || "—"
    this.thumbnailTarget.textContent = cover || "—"
    this.totalTarget.textContent = total

    const short = total > this.balanceValue
    this.balanceTarget.textContent = `You have ${this.balanceValue}`
    this.balanceTarget.classList.toggle("text-amber-300", short)
    this.balanceTarget.classList.toggle("text-zinc-500", !short)
    this.noteTarget.textContent = short
      ? "More than your balance: extras are skipped when credits run out, and the storyboard says which."
      : everyScene
        ? "Charged only for what's made: one AI image per scene, about 6 a minute. Failed items are refunded."
        : "Charged only for what's made: AI images only for scenes with no fitting real picture, usually far fewer than all. Failed items are refunded."

    this.hookOptionsTarget.hidden = !hookKey
    this.hookLookTarget.disabled = !hookKey
    this.hookWarningTarget.hidden = !this.constructor.PHOTO_LOOKS.includes(this.hookLookTarget.value)
    const sample = JSON.parse(this.hookLookTarget.dataset.samples || "{}")[this.hookLookTarget.value]
    if (sample) this.hookSampleTarget.src = sample
  }

  checked(field) {
    return this.element.querySelector(`input[name='project[${field}]']:checked`)?.value
  }
}
