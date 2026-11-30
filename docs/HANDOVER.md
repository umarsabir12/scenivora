# Handover: how to work on Scenivora, and what is next

Written 2026-11-10 by the research/search session, for the Claude sessions that take over Scenivora.
Read all of it before you change anything. `CLAUDE.md` still applies; this adds to it.

---

## 1. How to think

You are not a code generator waiting for tickets. You own the result: **a video a real audience
watches to the end.** Green tests are the minimum. The real check is the actual output: the picture
on screen, the voice through speakers, the cost on the bill.

- **Judge real output.** After a change that affects a video, look at the real result (render a
  frame, measure the audio, read the script) before you call it done. If the user says "it sounds
  like cheap speakers", measure it (`ffmpeg ... ebur128`, `astats`) and find the cause. Don't guess.
- **Research before building.** For any new provider or model, read its own docs/pricing page first.
  Write down the exact facts (price, limits, field names, license) and mark what you could not
  confirm. Then make **one cheap or free test call** to confirm the request shape before writing
  the service.
- **Find the cause, not the symptom.** Example: the "malware speakers" voice was two causes. The
  tts-1 source was low-fi (24 kHz mono, nothing above 12 kHz). The final mix also pushed it about
  11 dB louder through a hard limiter (crest factor 24 dB down to 14 dB).
- **Recommend; don't survey.** Give the options in a short table, then say which one you'd choose
  and why. The user decides.
- **Say when something is wrong**, even if it's your own earlier work. Say it plainly and fix it.
- **Be careful.** The user's words: "this time we need to be more careful, we will not destroy
  randomly."

## 2. Hard rules (never break these)

**Money**
- **Every paid API call needs the user's approval first.** Say what it is, how many calls and the
  expected cost in dollars, then wait for "yes". Free calls (MiMo while it's free, local ffmpeg)
  don't need approval, but say you're making them.
- Budget: **about $1 a day and $0.50 a run.** Research should be well under $0.40 (it now costs
  about $0.02–0.05). A script should cost under $0.10. `CLAUDE.md` says "$2–3 per video, never
  compromise quality". When the two conflict, the user's newer cap wins. Ask if unsure.
- Record every cost in `ApiUsage`, and update `docs/COSTS.md` with measured numbers.

**Data**
- **Never delete projects, scenes, uploads, AI images or blobs without the user's explicit
  confirmation of that exact deletion.** "Let go of the old projects" is not a delete confirmation.
- Test on **fresh projects or copies**, never on the project the user is working on.
- Before overwriting a file or a blob, look at what's there.

**Shared repo**
- More than one Claude session works in this repo. **Never edit, stage, revert or commit another
  session's uncommitted files.** Check `git status` first.
- Commit only your own files, by explicit path: `git add <new files>`, then
  `git commit --only <path> <path> ...`. zsh doesn't word-split variables, so write the paths out
  literally.
- Commit author is the user (see `CLAUDE.md`). Don't push or deploy unless asked.

**Keys**
- Keys live in `.env` only (git-ignored). Never print, paste, log or commit one. To check a key
  exists, print only its name or its length:
  `awk -F= '/^DEEPINFRA_API_KEY/{print length($2)}' .env`.
- **`DEEPINFRA_API_KEY=` is in `.env` but empty right now.** The user has to fill it in.

**Channel and content rules** (Great Men Stories, Daily Body Repair)
- Facts must be verified with 2+ independent sources. Never invent a quote, number or scene.
- Islamic history: **never show the faces of the Prophet ﷺ or the Sahaba**, in any medium (the
  `no_face` / `no_figure` depiction rules).
- AI images and clips: people only from behind or in silhouette, no real faces, no text, no logos,
  no made-up scoreboards.
- Uploads are private or scheduled; the user uploads. "Made with AI" is set to No. **Realistic AI
  video footage may need Yes under YouTube's rules.** Raise this with the user before AI clips go
  into a video.
- Use they/them for anyone whose pronouns you don't know.

## 3. Things that will bite you

- **Puma and the SolidQueue worker are usually running** (localhost:3000). The user may click
  buttons in the browser while your script runs, e.g. clicking "Generate voice" during a render
  replaced the voice blob and broke it. Check what's queued before you start a job, and tell the
  user when you're about to run one.
- **Restart `bin/jobs` after changing job or service code**, or it keeps running the old code.
- **commons.wikimedia.org is blocked by the user's ISP.** api.wikimedia.org, en.wikipedia.org,
  upload.wikimedia.org and wikidata work. Use `/thumb/.../330px-` URLs for previews.
- The local **ffmpeg has no libass and no drawtext**, so no burned-in captions or text.
- **The Desktop is iCloud-synced.** Offloaded ("dataless") files make reads and imports hang. Check
  with `find <dir> -flags +dataless`.
- The `timeout` command doesn't exist on this Mac.
- Voices: Scenivora currently has only the OpenAI voices (`alloy`, `ash`, `coral`, `echo`, `fable`,
  `nova`, `onyx`, `sage`, `shimmer`). Don't promise a voice the app doesn't have.

## 4. Where things stand

- Branch `feature/director`. Recent commits:
  - `b6ad7ba`: research with gpt-5-mini, 6 searches, low effort (about $0.02–0.05 instead of
    $0.40).
  - `20e5dcf`: "media first". `Ai::MediaCatalog` describes the library's pictures, `ScriptWriter`
    writes toward them, and `Ai::ShotPlanner` picks pictures by catalog id per paragraph.
- **Test video: project 22** (dev DB, user 2). Topic: "Cristiano Ronaldo retires from international
  football" (announced 5 Nov 2026).
  - 27 scenes: 19 real pictures and 8 AI images.
  - Voice: ash at 1.15×, 213 s. 1080p render, 3:33, no music, no captions.
  - Cost so far: **$0.52**.
  - **Not uploaded.** The user's verdict: no motion footage, and the voice sounds like cheap
    speakers. Both are being fixed below.
- Media-first services aren't wired into the UI yet. They were run from scratchpad scripts.

## 5. Task queue (in this order)

### Task 1: Voice through DeepInfra (start here)

**Decision made with the user:** default **MiMo-V2.5-tts**, fallback **Kokoro-82M**, OpenAI
`tts-1` last.

Verified facts (from DeepInfra and Xiaomi pages, 2026-11-10):

- **MiMo-V2.5-tts:** "$0.00 / 1M characters", "Free for a limited time" (no end date).
  - English voices: **Milo, Dean** (male); **Mia, Chloe** (female). `mimo_default` = Mia outside
    China.
  - A plain-English **style instruction** (sent in the `user` role, not spoken). Inline tags in the
    text: `(sad)`, `(gentle)`, `[sigh]`, etc.
  - Formats: mp3, opus, flac, wav, pcm. Default wav.
  - **No speed setting.** Get pace from the style instruction, or use ffmpeg `atempo` if needed.
  - Xiaomi's own API is chat-completions style: `messages`, `model`, `audio: {format, voice}`;
    audio comes back base64 in `choices[0].message.audio.data`.
  - **DeepInfra's exact JSON field names and the text length limit are NOT confirmed.** The API page
    didn't render them.
- **MiMo VoiceDesign:** a voice made from a text description (no built-in voices). **MiMo
  VoiceClone:** a voice from an mp3/wav sample of 10 MB or less, uploaded with
  `POST https://api.deepinfra.com/v1/voices/add` (multipart: `audio`, `name`, `description`),
  which returns `voice_id`.
  - Clone only the user's own voice or one with permission.
  - Both are free for a limited time. They're for later, not this task.
- **Kokoro-82M:** **$0.99 per 1M characters** (about $0.004 for a 3.5-minute video).
  - Endpoint: `POST https://api.deepinfra.com/v1/inference/hexgrad/Kokoro-82M`, header
    `Authorization: bearer $DEEPINFRA_API_KEY`, body `{"text": ...}` plus voice, speed (0.25–4),
    format.
  - It returns per-word timestamps (useful for captions later).
  - Best English voices by the model's own grades:
    - female: `af_heart` A, `af_bella` A-, `af_nicole` B-, `bf_emma` B-;
    - male: `am_michael` C+, `am_fenrir` C+, `am_puck` C+, `bm_george` C, `bm_fable` C.
  - `am_liam` is only grade D.

Steps:

1. Once the key is filled in, make **one free MiMo call** and one tiny Kokoro call (under $0.001;
   say so first). This confirms the request and response shape. Save the raw responses in your
   scratchpad, never in the repo.
2. Look at `app/services/ai/speech_generator.rb` and `app/jobs/generate_voice_job.rb` first.
   Callers depend only on `Result` and `Error`. Keep that.
   - Pick the provider from the voice name, so MiMo, Kokoro and OpenAI voices sit side by side.
   - Store a **style instruction** on the voice track, with a documentary default such as "calm,
     serious documentary narrator, steady, slightly brisk pace, short pauses before key moments".
   - Chunk with `NarrationParts` using the provider's limit. If the limit is unknown, test a long
     input and use a safe value.
   - Record cost: MiMo $0, Kokoro $0.99/M.
3. Tests with fakes, no network, matching the existing test style. Then `bin/rails test` and
   `bin/rubocop`.
4. Make **samples for the user**: the same paragraph of the Ronaldo script read by Milo and by Dean
   (MiMo), and by one Kokoro voice. Put them next to the current ash clip so the user can compare.
   The user picks the voice.

### Task 2: Gentler final mix (free)

`Media::Ffmpeg#finish` runs only `loudnorm=I=-14:TP=-1.5:LRA=11` on a quiet voice (about -25.6
LUFS). That squashes the voice. Change the narration chain to:

```
aresample=48000,highpass=f=70,acompressor=threshold=-24dB:ratio=2.5:attack=15:release=200:makeup=6dB,alimiter=limit=0.84:attack=5:release=60:level=false,loudnorm=I=-16:TP=-1.5:LRA=11
```

(soxr isn't available in this ffmpeg.) YouTube turns louder audio down anyway, so -16 LUFS loses
nothing. An A/B test of this chain on the project 22 voice showed only a small improvement: the
source voice is the main problem, so do Task 1 first. Re-measure after the change.

### Task 3: Images through DeepInfra (FLUX-1-schnell)

Current: gpt-image-1-mini, about $0.0128 an image (`app/services/ai/image_generator.rb`).

- **FLUX-1-schnell (recommended):**
  - Price: $0.0005 × (w/1024) × (h/1024) × steps, about **$0.004 at 1920×1080, 4 steps**.
  - Sizes 128–1920 per side, so 1080p and 1080×1920 for Shorts both work.
  - **Apache 2.0, commercial use allowed.** No negative prompt, no image editing.
- **PrunaAI p-image:**
  - $0.005 a flat per image; max 1440 px per side, so it needs upscaling.
  - Claims better prompt following. **License not stated**, so don't use it for the channel until
    the license is confirmed.
- Both work through the OpenAI-compatible endpoint
  `POST https://api.deepinfra.com/v1/openai/images/generations` with
  `{"model": ..., "prompt": ..., "size": "WxH", "n": 1}`. The image comes back as base64 in
  `data[].b64_json`.
  - Whether custom `size` values pass through this route is NOT confirmed. Test it.
- **Before switching:** a side-by-side test of the 4 AI-scene prompts from project 22, FLUX vs
  p-image vs the current images. About $0.04, so **ask first**.

### Task 4: MediaCatalog misalignment bug

`Ai::MediaCatalog` sometimes puts a picture's description on its neighbour in the same batch.

Seen in project 22:
- m40 "Cristiano_Ronaldo_Portugal.jpg" was described as Manchester United;
- m45 "View of Madeira Airport" was described as Ronaldo at Juventus.

Fix:
- have each answer echo the file title, and drop answers whose title doesn't match, in code;
- run `ImageVerifier` on the pictures the shot plan actually chooses (about $0.02 a video);
- run batches in parallel, with progress (300 pictures currently take 12 minutes, one batch at a
  time).

### Task 5: Motion footage (the user's main complaint: "there is no video in it")

- Free first:
  - Pixabay video (`Media::PixabayVideoSearch` exists) for stadiums from the air, flags, cities,
    a ball hitting the net, fans.
  - Commons video (it has almost nothing for Ronaldo/Portugal).
  - Real match footage is UEFA/FIFA-owned and gets Content ID claims, so never use it.
- Cut faster: change the picture every 3–5 s, not every 8 s.
- AI clips later, through DeepInfra:
  - **FastWan2.2-TI2V-5B**: $0.0225 per 5 s clip at 720p, half that at 480p; text-to-video only.
  - **Wan2.2-T2V-A14B**: $0.033/s.
  - Animating a real photo needs image-to-video: the cheapest is **Pixverse-6-I2V** at $0.045/s.
  - Raise the "Made with AI" question first (section 2).
- Extend the catalog and `ShotPlanner` so a paragraph can get a clip as well as a picture.

### Task 6: UI bugs found during the test

- Lock the "Generate voice" button while a render is running (it broke a render).
- Retry / "Try again" calls `store_candidates` in `FindSceneImagesJob`, which does a `destroy_all`
  that **deletes the user's uploads and AI images.** It should keep them.

## 6. How to report to the user

- The user is not a native English speaker. Use short, plain sentences and small tables. Put costs
  in dollars with the number of calls.
- Lead with the answer or the result. Then what it cost, then what you need from them (a decision,
  an approval, a key).
- Give files they should open as full absolute paths, and open them in Finder if helpful (`open -R`).
- Say plainly what you did, what you didn't do, and what failed, with the output.
