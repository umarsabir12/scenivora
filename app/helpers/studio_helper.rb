# The studios' shared form pieces (Video studio, Image studio, Text to speech): a choice shown as one
# row (the look, voice or engine picked) that opens its cards on Change and closes once one is picked
# (the studio controllers' closeRow), and the numbered step headings.
module StudioHelper
  # "Create me a thumbnail", "Make an image of" and the like, at the start of a prompt.
  REQUEST_OPENING = /\A(?:please\s+)?(?:can\s+you\s+)?(?:create|make|generate|draw|design)\s+(?:me\s+)?(?:an?\s+|the\s+)?
                     (?:youtube\s+)?(?:thumbnail|image|picture|photo|illustration|video|clip)\b\s*(?:of|for|about|showing)?[:\-]?\s*/ix

  # A result card's caption: the prompt without a request opening, so the subject shows ("Create me
  # a thumbnail Why Looking Poor…" reads "Why Looking Poor…"). The viewer and tooltip keep it whole.
  def creation_caption(prompt)
    whole = prompt.to_s.squish
    caption = whole.sub(REQUEST_OPENING, "").presence || whole
    caption.sub(/\A./) { |first| first.upcase }
  end
  STUDIO_ROW_SUMMARY = "flex cursor-pointer list-none items-center gap-4 rounded-xl border border-white/10 bg-black/20 px-4 py-3 transition " \
                       "hover:border-white/25 group-open:rounded-b-none group-open:border-[#f4b545]/40 group-open:bg-[#f4b545]/[.04] " \
                       "[&::-webkit-details-marker]:hidden".freeze
  STUDIO_ROW_BODY = "rounded-b-xl border border-t-0 border-[#f4b545]/40 bg-black/20 p-3".freeze

  # "01 — Describe the shot", with an optional quieter note after the title.
  def studio_step(number, title, note = nil)
    tag.p(class: "studio-mono flex items-center gap-2 text-[11px] uppercase tracking-[.18em] text-zinc-500") do
      safe_join([ tag.span(number, class: "text-[#f4b545]"), tag.span("—", class: "text-zinc-700"), title,
                  (tag.span(note, class: "normal-case tracking-normal text-zinc-600") if note) ].compact, " ")
    end
  end

  # The row's Change / Done label.
  def studio_change_tag
    tag.span(safe_join([ tag.span("Change", class: "group-open:hidden"), tag.span("Done", class: "hidden group-open:inline") ]),
             class: "studio-mono shrink-0 rounded-md border border-white/10 px-2.5 py-1 text-[10px] uppercase tracking-wider text-zinc-300")
  end
end
