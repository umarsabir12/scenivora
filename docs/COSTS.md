# Costs and expenses

Last checked against OpenAI's pricing page: **2026-10-24**. Prices change, so re-check before
relying on these numbers. The app's price constants live in code and must match:

- `Ai::TextGenerator::PRICING_PER_MILLION` (text)
- `Ai::SpeechGenerator::PRICE_PER_MILLION_CHARACTERS` (speech)

## Short answer

- **One script (4–6 minutes):** about **$0.10** with research. Research with `gpt-5-mini` (up to 6
  searches) about $0.03, its fact check against the cited Wikipedia articles about $0.01 (measured
  $0.0291 + $0.0099 on project 40's brief, 2026-11-30), then `gpt-5.5` writing from it $0.05-0.10
  (a second call that picks paragraphs to cut adds about $0.02 when the first draft runs over
  110%). Rewrites with the same brief reuse the research. With the Director `off`, `gpt-4o-mini`
  writes from the brief alone for about **$0.0007**. (Research with `gpt-5.5`, before 2026-11-10,
  cost $0.48-0.51.)
- **One voice-over (5 minutes, Kokoro-82M):** about **$0.005** at list price. The `tts-1` figures
  further down are from before the switch on 2026-12-17.
- **Running the test suite:** **$0**. Tests never call OpenAI.
- **Setting up all nine voice samples, once:** about **$0.005**. After that, playing them is free.

## Prices used

| Service                     | Model         | Price                          | Source                  |
| --------------------------- | ------------- | ------------------------------ | ----------------------- |
| Script (input)              | `gpt-4o-mini` | $0.15 per 1M input tokens      | OpenAI pricing page     |
| Script (output)             | `gpt-4o-mini` | $0.60 per 1M output tokens     | OpenAI pricing page     |
| Voice-over                  | Kokoro-82M    | $0.99 per 1M characters        | DeepInfra model page, 2026-12-17 |

The defaults are `gpt-4o-mini` for scripts and Kokoro-82M for voices. Override the script
model with `OPENAI_TEXT_MODEL` in `.env`.

## Cost per video

Estimates assume about 155 words per minute (measured on real narrations; Coral reads about 170), about 0.75 words per token, about 6 characters per word
(including spaces), and about 400 input tokens for the script prompt.

| Video length | Words  | Script (text)  | Narration characters | Voice (`tts-1`) | Voice (`tts-1-hd`) |
| ------------ | ------ | -------------- | -------------------- | --------------- | ------------------ |
| 3 minutes    | 450    | ~$0.0004       | 2,700                | ~$0.041         | ~$0.081            |
| 5 minutes    | 750    | ~$0.0007       | 4,500                | ~$0.068         | ~$0.135            |
| 10 minutes   | 1,500  | ~$0.0013       | 9,000                | ~$0.135         | ~$0.270            |

**Each rewrite of a script costs the same as the first script.** Each voice regeneration costs
the same as the first voice. Voice samples are paid once per voice and then reused.

**Voice samples:** the sample sentence is 50 characters, so one sample costs about $0.00005 with Kokoro.
The 28 shipped Kokoro samples were generated once for $0.0014 in total. Playing them is free:
they are static files in `public/voice_samples/`, so no request goes to DeepInfra. Regenerate a sample
only if you change its text or voice list.

**Scene images:** searching Wikipedia, Wikimedia Commons and Pixabay, scoring the results and
filler footage are free. The paid parts are the scene plan, the picture check, the picture scout
and AI images; see **Checking pictures** and **AI scene images** below.

**Media first** (long videos of real pictures): the picture catalog looks at up to 252 pictures and
clips with `gpt-5-mini` (16 low-detail previews a call), about $0.065 a video, and the shot plan that
gives each scene its catalog picture is one `gpt-5-mini` call of about $0.02. Measured on project 22
(5 November, from a scratchpad script): 300 pictures $0.075, shot plan $0.02 a try. Not yet measured
inside **Create video**. A script whose opening fails the hook check adds one small rewrite call,
about $0.005. Every script written from research is then checked against it (`script_check`, one
`gpt-5-mini` call, $0.25/$2.00 per 1M tokens): estimated $0.003–0.005, not yet measured (OpenAI out of
credit on 2026-12-11). Gathering the pictures is free (about 45 seconds for project 49's 12 articles).

**Speed previews** are played in the browser, so they cost nothing. Only the final narration sends
the chosen speed to OpenAI.
**Budget guide:** at about $0.07 per 5-minute video, $5 of credit covers roughly 70 videos of that
length, or several hundred scripts with no voice-over.

## Checking pictures

- **Scene plan from research:** projects researched before their script (every Create video
  project) are planned by `gpt-4o-mini` from that research, under a cent. The Director's plan
  below is only used for projects without research.
- **Director (research and plan):** one call per project with `gpt-5.5` and OpenAI web search
  limited to Wikipedia. Measured $0.26 for 12 scenes (28k tokens, 3 searches, 67 s). Prices:
  $5 per 1M input tokens, $30 per 1M output tokens (reasoning counts as output), $10 per 1,000
  searches. Compared on the same project: `gpt-5-mini` $0.10, `gpt-4.1` $0.05, but neither planned
  as well (gpt-4.1 never named the key articles). Not used in "AI images for every scene" mode.
- **Scoring:** free. Candidates are scored in code (`Media::CandidateScore`) and only the best 4 per
  scene reach the picture check. It replaced a one-call relevance check (measured $0.0006 for 14
  scenes) and roughly halves the previews the picture check looks at.
- **Filler footage:** free. A fixed list of Commons clips (`config/fillers.yml`); no search or AI call.
- **Wikipedia article pictures:** free (no key, no AI); one request per article, up to about 18 per video.
- **Picture check:** one call per scene with up to 6 small previews (3 before October 2026), estimated
  $0.002 per scene, about double the 3-preview check ($0.001, about 6,400 tokens). About $0.05 for a
  5-minute video.
- **Picture scout:** a small `gpt-5-mini` search agent for each scene still without a picture
  (at most 10 per run), up to 6 model calls with low-detail previews. Estimated 1-2 cents a scene
  (to be measured), plus about $0.002 for the picture check of its choice. It replaced the Director's
  storyboard review (measured $0.05-0.16) and the second-chance query rewrite.
- **Measured on a 10-scene project (Panama Canal):** the whole fetch, including planner, relevance
  check, picture checks and second chance, cost $0.0145 and took about 3.5 minutes.

## Image studio

- **Since 2026-12-04 on OpenAI `gpt-image-2.6-flare`** (its replacement for `gpt-image-1-mini`, shut down
  2026-12-01): $5 / $8 / $30 per million text-in / image-in / image-out tokens. **Measured $0.0285** for one
  1536×864 YouTube thumbnail with a title, cinematic look, in 10 seconds (2026-12-04). The title came out
  crisp and correctly spelled.
- **Runware engines, one test thumbnail each (2026-12-04, same prompt with a quoted title, $0.131 in all):**
  FLUX 3 Klein $0.0024 (7 s), FLUX 3.1 Image $0.015 (10 s, Runware's 50% offer), Seedream 5.5 $0.02 (19 s),
  Nano Banana 2.1 $0.0337 at 1376×768 (10 s), Ideogram 4.6 $0.06 (16 s; Runware lists $0.008). All spelled
  the title right; Seedream's subject covered part of it.
- **Characters (a reference picture sent along):** FLUX 3.1 with one reference picture **measured $0.015**
  at 1344×768 in 9 seconds (2026-12-04), the same as without one. Runware's pages hint at extra charges per
  reference picture on Seedream 5.5 (about $0.008) and Nano Banana 2.1, and a higher image-to-image price on
  Ideogram 4.6; unconfirmed, so those engines don't take characters yet.
- **Character drafts (FLUX 3 Klein, 2026-12-04):** a draft face measured **$0.0024**; with the picked face
  as a reference picture ("More like this one") **$0.0059**, more than twice as much. Four of each: $0.0096
  and $0.024. A face is 1 credit, an angle ("More like this one") 2. FLUX 3.1 with five reference pictures
  (front and four angles) measured $0.015, the same as with one.
- **Research niche (Ai::NichePicker, 2026-12-07):** one gpt-4o-mini call per new research, about $0.0001
  (estimated from Suggest with AI, same model and size), recorded as `research_niche`.
- **Suggest with AI (character description):** one gpt-4o-mini call per click, measured about $0.00008
  (2026-12-04); free to the user, recorded as `suggest_character`.

## Opening clip

- **Since 2026-12-04: 5 seconds on MiniMax H3 Lite at 480p, $0.0625 measured** (project 50, Runware's 50%
  promotion; $0.125 at list), 25 credits. FastWan 2.2 on DeepInfra makes the same 5-second clip at 720p
  for $0.0225 (list, deepinfra.com 2026-12-04; Runware's cheapest, P-Video-2-Pro, is $0.05 at 480p) and is
  configured to switch back to once the DeepInfra account has a balance.
- 2026-12-03 to 12-04 on MiniMax H3 Lite at 768p: about $0.10 for 5 seconds, $0.20 for 10 (measured
  $0.10 per 5 s on four Video studio clips, with Runware's 50% promotion). It was Wan 3.0 at 720p: $1.00 per
  10-second clip once the Wan discount ended, about 85% of every video's cost (projects 44 to 48, $6.40 of
  $9.95 spent from 28 Nov to 2 Dec). The clip is now as long as scene 1's narration, usually 5 seconds.

## AI scene images

- **On 2026-12-01 realistic looks (photo, cinematic, vintage) moved to `gpt-image-1-mini` ($0.0131 an
  image measured, 17 s), but OpenAI shut that model down the same day, so they are back on FLUX klein
  ($0.0011) until its replacement, `gpt-image-2.6-flare` (about $0.02–0.04 a medium image by third-party
  estimates, unconfirmed), is tested.** Three runs of prompt fixes
  on klein gave 0 of 6 usable period pictures (modern parkas and camouflage); gpt-image-1-mini passed
  2 of 2. About 8 AI pictures in a 4-minute video: about $0.10 with checks, against $0.02 before.

- **Period look and AI picture check (since 2026-12-01):** one `period_look` call per video
  (gpt-4o-mini, $0.0001–0.0002 measured) and one `ai_image_check` per AI picture (a 512px preview at
  high detail, $0.0013–0.0014 measured). A picture that fails is made once more, so a failure costs
  one more image ($0.013 realistic, $0.0011 drawn) and check. Checks come to about $0.01–0.03 a video.
- **Cast notes (since 2026-12-09):** one `cast_notes` call per video that shows real people (gpt-4o-mini,
  research facts and scene lines in, a short JSON list out). Measured on project 58: $0.0002–0.0003 a call
  (about 1,100–1,250 tokens).

- **Measured cost: $0.0127 per image** (`gpt-image-1-mini`, medium, 1536x1024; 4 images measured).
  A 5-minute video with every scene as AI costs about $0.38; with real photos first, typically
  10–20 suggested scenes, about $0.13–0.25.

- **Runware, FLUX.2 klein 4B (`runware:400@4`): measured $0.0006 per image** at 1344x768 and
  768x1344 for short test prompts (4 images, 2–4 seconds each, 2026-11-16), and **$0.0011 per image**
  for real scene prompts, which are longer (16 images in project 25, 2026-11-18). Cost from Runware's
  `includeCost`. About 12× cheaper than OpenAI. Used when `IMAGE_PROVIDER=runware` (the setting since
  2026-11-17). Runware is prepaid with a $20 minimum top-up; bought credit doesn't expire.

- **Runware, FLUX 3 Video (`bfl:flux@3-video`), used by Create video.** Runware's model page
  (2026-11-18): **$0.17 per second at 720p, $0.29 at 1080p** for text or image to video; sound is
  included; 5–20 s clips; 720p or 1080p only. Draft mode ($0.04/s at 720p) can't take a starting
  image. **Measured: $0.8571 for a 5 s 720p clip**, twice (once from an archive photo, once from an
  AI picture), 78–99 s to make, 1280x704 at 24 fps. Not confirmed: the commercial-use licence for
  the output. A still archive photo came out as little more than a slow zoom, which the render does
  for free; it earns its cost on shots with movement (cavalry, water, fire).
- **Other Create video engines on Runware** (model pages read 2026-11-19; list prices, not yet
  measured):
  - **Wan 3.0 (`alibaba:wan@3.0`):** $0.05/s at 480p, $0.10 at 720p, $0.20 at 1080p. A 70% promotion
    was running ($0.015/$0.03/$0.06). 2–30 s, sound switch.
  - **LTX-2.3 Fast (`lightricks:ltx@2.3-fast`):** $0.03/s "720p", $0.06 "1080p", $0.12 "2K". Sizes
    must be multiples of 64 and the page doesn't say which sizes fall in which tier: its own example
    prices 1280x768 at the 1080p rate. We send 1024x576 and assume the $0.03 tier until measured.
  - **MiniMax H3 Lite (`minimax:h3@lite`):** $0.025/s at 480p, $0.04 at 768p (no 720p). A 50%
    promotion was running. 4–15 s.
  - FLUX 3 Video's $0.04/s is its draft mode only, which can't start from a picture.
- **Veo and Kling on Runware** (each model's schema.json read 2026-11-24; list prices, not yet
  measured; no promotion seen). Sound costs extra on all four:
  - **Veo 3.1 Fast (`google:3@3`):** $0.10/s at 720p/1080p, $0.15 with sound ($0.30 / $0.35 at 4K,
    not offered). 4, 6 or 8 s. 16:9 or 9:16 only. Prompt rewriting is always on.
  - **Veo 3.1 (`google:3@2`):** $0.20/s at 720p/1080p, $0.40 with sound ($0.40 / $0.60 at 4K, not
    offered). Same lengths and shapes as Fast.
  - **Kling 3.0 Pro (`klingai:kling-video@3-pro`):** $0.112/s at 1080p, $0.168 with sound. 3–15 s
    (we offer 5, 10, 15). 16:9, 9:16 or 1:1.
  - **Kling 2.6 Pro (`klingai:kling-video@2.6-pro`):** $0.07/s at 1080p, $0.14 with sound. 5 or 10 s.
  - Credits (2× list): Lifelike 20/30 per second (silent/with sound), Premium 40/80, Action 23/34,
    Motion 14/28. A 6 s Veo 3.1 Fast clip with sound: 180 credits, about $0.90 list. A 10 s Kling 3.0
    Pro clip with sound: 340 credits, about $1.68 list.
  - Licences: no page states commercial-use terms for the output.
- **Documentary extras** (picked on the new-video form, charged in credits when made):
  - AI images: 5 credits each, one for every scene with no fitting real picture, with no cap (the
    old 15-image cap was dropped on 2026-11-19). Our cost on Runware klein about $0.0011 each, so
    even every scene of a 10-minute video (about 60) is about $0.07.
  - Opening clip: 5 seconds at `Project::HOOK_QUALITY` (480p) on the hook engine, at the Video studio
    rate: MiniMax H3 Lite 25 credits (~$0.125 list, $0.0625 on promotion); FastWan on DeepInfra would be
    5 credits ($0.0225). Plus one AI Enhance call (~$0.0001) and one picture check (~$0.002). Until
    2026-12-04 it was as long as scene 1 (up to 10 s) at 720p or the engine's nearest: Draft (MiniMax
    768p) 80 credits at 10 s, Balanced (Wan 720p) 200 (~$1.00).
  - AI thumbnail: 5 credits; one image, about $0.0011 on Runware.
- **Create video credits:** 1 credit = $0.01 to the user, and a second costs 2x the list price,
  rounded up: Cinematic (FLUX) 34 at 720p / 58 at 1080p, Balanced (Wan) 10 / 20 / 40, Fast (LTX) 6,
  Draft (MiniMax) 5 / 8. Pricing on list prices keeps the margin when promotions end.
- **Direct multiple clips (Video studio films):** each take is a Video studio clip at the prices
  above; the last-frame start and joining the takes are local ffmpeg, free. A 60-second film at
  list prices costs us about $10.20 (FLUX 720p), $17.40 (FLUX 1080p), $12 (Wan 1080p) or $2.40
  (MiniMax 768p) before retakes; the user pays 2x in credits for every take, retakes included.
  A draft take is MiniMax H3 Lite at 480p (5 credits a second; list $0.025/s, so $0.125 for 5 s)
  and a generated start frame is one AI image (5 credits; about $0.0011 on Runware).
- **Film Agent (Video studio's third tab):** the plan is one `gpt-6.1-terra` call (`film_plan` in
  `ApiUsage`, free to the user). **Measured $0.0114 for a 30-second film** (3,054 tokens, 2026-12-19,
  a four-character rooftop fight on MiniMax H3 Lite's 5/10/15 s lengths); it moved off the retired
  `gpt-5-mini` that day. The
  film's takes then cost what Direct multiple clips' do. A 5-minute film is 300 s of clips: at list
  prices about $9 (Fast), $12 (Draft 768p), $30 (Balanced 720p) or $51 (Cinematic 720p) to us, and
  2x that in credits, before retakes. The setup page's estimate (`Film.agent_estimate`) is a lower
  bound: shots are rounded up to the engine's lengths.
- **AI Enhance (Create video), `gpt-4o-mini`: measured $0.000096 per call** (2026-11-19). Free to
  the user; recorded in `ApiUsage` against the user.

- Model: `gpt-image-1-mini` (cheapest image model on OpenAI's pricing page, checked 2026-10-26):
  $2.00 per 1M text input tokens, $8.00 per 1M image output tokens. The page gives no per-image price.
- The app records each image's real cost from the token usage the API returns (`ApiUsage`, operation
  `ai_image`). No image has been generated yet, so there is no measured per-image cost.
- Users pay in app credits (`CREDITS_PER_AI_IMAGE`, placeholder 5). The dollar value of a credit is
  not decided.

## Music, render and publish

- **Music:** free. Tracks come from Wikimedia Commons, and uploads are your own.
- **Render:** free. ffmpeg runs on this machine. Large videos use local disk under `storage/`.
- **Teaching board:** the drawing is free (`rsvg-convert` and ffmpeg on this machine). Planning it is one
  call on the script's model per video (`Ai::BoardPlanner`, recorded in `ApiUsage` as `board_plan`):
  measured $0.041 for a 13-scene Short on gpt-5.5 (2,449 tokens, project 6, 2026-12-18). Also $0.050 for 16 and 13 scenes (projects 7 and 8).
  A board video makes no picture checks, AI images or opening clip, so it costs less than any picture
  video: whole Shorts measured $0.147 (Pythagoras, 16 scenes) and $0.110 (y = 2x + 1, 13 scenes)
  against $0.222 for the same kind of Short with AI pictures (project 5).
- **Captions (SRT):** free. Timings come from measuring the narration parts and their pauses (local ffmpeg).
- **YouTube details:** one text-model call per **Write details** click, about $0.0005 for a
  5-minute script with `gpt-4o-mini` (estimate; recorded in `ApiUsage` as `metadata`).

## Single tools (sidebar: Create)

- **Text to speech:** Kokoro-82M on DeepInfra, $0.99 per 1M characters (was `tts-1` at $15), so the 10,000-character maximum costs
  about $0.01 and a 1,000-character text about $0.001. Recorded in `ApiUsage` as `create_speech`
  against the creation. Users pay 1 credit per started 1,000 characters (placeholder, set in
  `config/creation_models.yml`). Measured with `tts-1` on 2026-11-11: 161 characters cost $0.0024 (matches the
  rate), 9.9 s of audio, 24 kHz mono MP3 at -24.5 LUFS. Downloads are now mastered locally (free) to
  48 kHz, about -16 LUFS.
- **Create image:** OpenAI `gpt-image-1-mini`, medium quality, about $0.013 per image (cost read from
  the response's token usage). Recorded as `create_image`. Users pay 5 credits per image
  (placeholder). Measured 2026-11-11: **$0.0127** for one 1536x1024 photo. A prompt naming a real
  person and a film character was refused by OpenAI's safety check (400 `moderation_blocked`); no
  cost was recorded and the credits were refunded.
- **Create video, Write text:** no models yet, so no cost.

## Free items

- Test suite (`bin/rails test`): mocked, no network calls, no cost.
- PostgreSQL, plus Solid Queue and Solid Cache (stored in PostgreSQL, so no Redis): run locally, no cost.
- ffmpeg and ffprobe: free and open source, installed locally.
- Rails, Devise, Tailwind and the other gems: free.

## Cost controls

1. **Set a monthly usage limit** on the OpenAI dashboard (**Settings → Limits**). This is the
   hard stop, and it protects you from a bug that loops.
2. **Each project stops at $0.50** (`Project::COST_CAP_USD`, `PROJECT_COST_CAP_USD` to change it).
   Before each paid step is queued, what the project has spent plus estimates for the steps still
   running (`STEP_ESTIMATES_USD`: AI image $0.006, opening clip $0.07, thumbnail $0.02) must stay
   under it; each step checks again before it runs. A skipped step says so and refunds its credits:
   AI images and the opening clip leave the scene for the user, and research, script and picture
   steps stop the run. The voice and YouTube details (under a cent) are never skipped.
3. **Do not run live tests in a loop.** Use one short script and one short voice sentence to check
   connectivity. That costs under $0.10 in total.
4. **Use the tests for development.** They never call OpenAI and cost nothing.
5. **Check actual usage.** The app records every paid call in the `api_usages` table. In a Rails
   console, `ApiUsage.group(:operation).sum(:cost_usd)` shows the totals by operation. These totals
   are estimates from our price constants. The OpenAI dashboard shows the real bill.

## Expense log

Record real charges here as you incur them. Use the OpenAI dashboard for the amounts.

| Date       | Item                              | Amount (USD) | Notes                          |
| ---------- | --------------------------------- | ------------ | ------------------------------ |
| 2026-10-24 | Cost estimates written            | $0.00        | No API calls made              |
| 2026-10-24 | Test script generation (project 4) | $0.00        | Rejected with HTTP 429: no API credit. Retry after adding credits. |
| 2026-10-24 | Two test script generations       | $0.00052     | Versions 1 and 2 of project 4 (estimate from our price constants) |
| 2026-10-24 | Voice sample files (9 voices)     | $0.00525     | One-time generation, saved to public/voice_samples |
| 2026-10-26 | Scene image search (Commons, Pixabay) | $0.00 | Free sources, no paid API calls |
| 2026-10-24 | Voice name check (rejected calls, one 1-character call) | $0.00002 | Confirmed tts-1's accepted voice names |
| 2026-11-11 | Text to speech tool, live check (1 `tts-1` call, 161 characters) | $0.0024 | Confirmed the credit charge, recorded cost and MP3 output |
| 2026-11-16 | Runware klein 4B test (4 images)  | $0.0024      | Confirmed request shape, sizes and the reported cost |
| 2026-11-16 | Runware klein prompt-rule tests (4 images) | $0.0024 | Found the face rule made FLUX add people; fixed |
| 2026-11-17 | Voice comparison (Inworld TTS-2 on Runware, tts-1), 424 chars each | $0.0212 | $0.0148 + $0.0064; kept tts-1 for cost |
| 2026-12-17 | Kokoro-82M first call (47 chars, voice michael) | $0.000047 | Reported by DeepInfra, matches $0.99/1M; 4.45 s, 24 kHz mono MP3 |
| 2026-12-17 | Kokoro voice samples (28 calls, 50 chars each) | $0.0014 | `public/voice_samples/`, 3.6–4.2 s each |
| 2026-11-18 | Full video, project 25 (Shackleton, 5:22) | $0.3072 | Script $0.085, voice $0.073, research $0.050, picture check $0.049, scout $0.028, 16 AI images on Runware $0.018 (8 redone), scene plan $0.003, metadata $0.0003 |
| 2026-11-18 | FLUX 3 Video tests on Runware: 2 clips, 5 s at 720p, plus 1 starting picture | $1.7153 | Archive photo animated ($0.8571, a zoom only); Ottoman cavalry from an AI picture ($0.0011 + $0.8571, real action). A draft request was refused before running: draft mode can't take a starting image |
| 2026-11-19 | Look samples for the style picker: 5 Runware klein images, one per look | $0.0055 | Same desert-caravan scene in each look; saved to app/assets/images/looks |
| 2026-11-19 | AI Enhance live test (1 gpt-4o-mini call, "cavalry charge") | $0.000096 | 80-word shot with a tracking camera; no real names, text or gore |
| 2026-11-24 | Video type tests: research + script for 5 types (projects 27–31, test user) | $0.4759 | Countdown 4 min $0.1004, Explainer 4 min $0.1098, Motivation 3 min $0.0788, Mystery 4 min $0.1253, Sleep story 4 min $0.0616. Scripts ran 3–30% over the word target |
| 2026-11-24 | Look samples for the 8 drawn looks: 12 Runware klein images (8 plus 4 retries) | $0.0132 | Stickman needed 3 tries (clothed bodies until the style was also named before the subject); anime and pixel art 2. Pixel art is only partly pixelated. Saved to app/assets/images/looks |
| 2026-11-24 | Look samples redone with a fitting subject per look (12 Runware images + 1 retry; Oil painting keeps the caravan) | $0.0143 | A desk idea for Stickman, a growing seed for Whiteboard, a fox for 3D animated, a knight for Pixel art (now truly pixelated). Comic retried: a sign had letters |
| 2026-11-24 | Scene planner re-run on project 34's script (no images), to check the no-writing rule | $0.0015 | The planner still asked for writing in 4 of 17 scenes; the drawn-look safety net (`Scene#without_writing`) cleaned all of them, and a fifth |
| 2026-11-24 | Second full test video, project 34 (test user): same brief, after the wordless rules, voice-speed sizing and details on Finish | $0.1724 | Research $0.048, script $0.062, 17 images $0.019, voice $0.041, scene plan $0.001, thumbnail $0.001, metadata $0.0002. 2:53 for a 3-min target; 14 of 17 pictures without writing (the 3 others were planned as written notes, a formula and a card); title and tags written; -16.1 LUFS |
| 2026-11-24 | Full test video, project 33 (test user): 3-min Stickman Explainer, AI image for every scene, Create video then Finish my video | $0.1409 | Research $0.028, script $0.052, 16 Runware images $0.018, scene plan $0.001, thumbnail $0.001, voice $0.037, then 4 images redone with the wordless rules $0.004. 5.5 minutes end to end; 2:31 long for a 3-min target; mix -15.9 LUFS |
| 2026-11-24 | Landing page clip: FLUX 3 Video, 5 s at 720p, text only ("open-world game" style coastal drive, no game named) | $0.8571 | 47 s. A real drone swoop behind the car; no text, logos or badges |
| 2026-11-24 | Landing page clip: MiniMax H3 Lite, 5 s at 768p from the 3D animated look sample (first real MiniMax call) | $0.10 | 38 s. Real motion (the fox walks, turns, trots off), clean, no text. Half the $0.20 list price: Runware's 50% promotion |
| 2026-11-24 | Explainer re-run with plain-words rules (project 32, research reused from 28) | $0.0754 | Jargon gone (no receptors or pathways), but it described "diagrams"; rule reworded. 767 words for 600 |
| 2026-11-24 | Length tests on the stored Mystery script (775 words, target 600) | $0.0598 | Rewrite-shorter call $0.0369: 765 words. Pick-paragraphs-to-cut call $0.0229: 586 words, reads cleanly |
| 2026-11-30 | Full video, project 40 (Tandey and Hitler, 3:57, 10 s Kling 2.6 Pro opening clip) | $0.9033 | Opening clip $0.70, script $0.056, voice $0.054, picture checks and scout $0.05, research $0.028, 7 AI images and thumbnail $0.009. 11 min end to end. Research wrote Tandey's birth, enlistment and death from memory (1877, 1895, aged 100; really 1891, 1910, 86) |
| 2026-11-30 | Research with the new fact check, project 40's brief (research not saved) | $0.0390 | Research $0.0291 (2 searches, 46 s), article text free (3.5 s), fact check $0.0099 (16k tokens, 42 s); 93 s in all, against 25 s before. All three wrong facts now right; 11 confirmed, 3 true facts wrongly demoted (each joined 3+ sentences; quotes allowed raised from 2 to 4 after) |
| 2026-12-01 | Picture fixes on project 43 (copy of 42): new picture step, then 3 runs of AI pictures with the period look and check on FLUX klein, then 2 on gpt-image-1-mini | $0.1849 | Picture step $0.080 (planner $0.003, 25 checks $0.052, scout $0.025): 17 real photos, 7 left for AI (was 11). Klein, 35 images $0.039 and checks $0.034: 0 of 6 scenes usable in the last two runs (modern parkas, AK-style rifles), all caught by the check. gpt-image-1-mini: 2 images $0.026, both period-correct, checks $0.003 |
| 2026-12-01 | Home page showcase: 4 look samples animated in Video studio (Draft, MiniMax H3 Lite, 768p, 5 s, from the picture; creations 23–26) | $0.40 | $0.10 each, as the fox clip; watercolour street, clay baker, pixel castle, anime rooftop, all usable first time. The Thermopylae shots and the hero loop were free (existing clips, ffmpeg) |
| 2026-12-04 | Character test: 1 FLUX 3.1 image on Runware with the Documentary photo sample as the reference picture | $0.015 | Same face, glasses, cap and jacket in a new scene (a boat in a storm); 9 s. No extra charge for the reference |
| 2026-12-04 | Suggest with AI tests: 4 gpt-4o-mini calls (Old Captain, Nurse Amina twice, Napoleon) | $0.0003 | About $0.00008 a call (less than estimated). Captain good; Nurse began with her name and feelings until the instructions were tightened; Napoleon came out as the real Napoleon |
| 2026-12-04 | Character drafts on the user's account (session test-old-captain): 4 Klein faces, then More like this one (4 Klein with the 2nd as reference) | $0.0332 | Faces: $0.0024 each, four different men matching the description, plain background. More like this one: $0.0059 each, the face kept exactly but all four near copies (same pose and expression) |
| 2026-12-04 | Character angles on the user's account: More like this one from draft 71 (3/4 left, 3/4 right, side, smiling on Klein), then "Captain Test" saved with them and one FLUX 3.1 image with all 5 pictures | $0.0386 | Angles $0.0059 each: the same man, really turned. The FLUX 3.1 image (a storm at the wheel) kept the face, cap and coat, $0.015, no extra for 5 reference pictures |
| 2026-12-04 | Starter cast: 6 characters, each 4 Klein fronts (one picked) and 4 angles; Captain Reyes's angles drawn twice | $0.224 | 52 images. The first cinematic angles put her in camps with flags: "in a new scene" in the character lead, now removed. Cartoon and stickman angles barely turn |
| 2026-12-05 | Character in a film, on the user's account (film 8 "Character test"): Captain Test in 2 shots, each a FLUX 3.1 start picture with his 5 pictures and a 5 s MiniMax H3 Lite take at 768p | $0.23 | Start pictures $0.015 each, takes $0.10 each; 90 credits. The same captain on a deck at dawn and in a tavern at night; the face held through both clips, drifting a little in the last second of the second |
| 2026-12-08 | First media-first video, project 56 (Tariq ibn Ziyad, 3 min, to the storyboard) | $0.318 | Research $0.088, catalog $0.083 (240 pictures, 164 described), script $0.045, shot plan $0.022, scene plan $0.002, opening clip $0.063 (failed its check: no period look before 1500), its check $0.001. 9 minutes to the storyboard. All 23 scenes from the catalog, about 9 not matching; fixed after |
| 2026-12-09 | Cast notes on project 58's script (5 gpt-4o-mini calls while fixing the prompt, nothing saved) | $0.0012 | $0.0002–0.0003 a call. First answers invented glasses and a moustache and two made-up people; now only sex, age, ethnicity and skin, and only names the text writes |
| 2026-12-09 | Project 59 (Jackie Robinson, 3 min, media first) | $0.105 | Research $0.089, fact check $0.016, niche $0.0000. Stopped at the picture catalog: the OpenAI account ran out of credit (429 insufficient_quota) |
| 2026-12-09 | Runware FLUX 3 Klein, 6 pictures of Jackie Robinson (2 rounds of 3, no picture check: OpenAI out of credit) | $0.0144 | $0.0024 each. Round 1: same person each time, but gibberish on a team jersey and men in fedoras crowding every shot. Round 2, after plain uniforms and no clothes list for named people: both fixed |
| 2026-12-19 | Film Agent fight test (film 9 "The Hammer-Mould", 4 new characters): 7 Klein faces, 2 plans, 3 FLUX 3.1 start pictures with a character, 3 test clips (MiniMax H3 Lite 480p, 5 s) | $0.285 | Faces $0.0012 each (2 redrawn: Klein drew "pale scar" and "broken nose" as fresh wounds). Plans $0.0114 and $0.0103 (gpt-6.1-terra); up to 2 more cut off by the Mac sleeping, unrecorded. Start pictures **$0.0225 each**, not $0.015: Runware's 50% offer on FLUX 3.1 seems over. Test clips $0.0625 each (MiniMax promotion still on). The engine took the fight shots; the shot's own character kept their face, the second fighter in a shot was a new face each time |
| 2026-12-19 | Film 9 shot 3 remade on Kling 2.6 Pro (1080p, 5 s, silent) from the same start picture and scene as its MiniMax test clip | $0.35 | 70 credits, list price, ~5 min to make. Next to MiniMax 480p: real movement (Mira advances and sweeps, Kael ducks past, the camera tracks him to the edge), the sword stays in her hand, faces and the rainy night hold. MiniMax barely moved |
|            |                                   |              |                                |

## Revision history

- 2026-10-24: first version. Prices checked against OpenAI's pricing page.

## Model change, 2026-12-16

OpenAI shut down `gpt-5-mini` on 2026-12-11, so research, the script check and the shot plan failed
and scripts were written unresearched. Read on developers.openai.com on 2026-12-16 (per 1M tokens,
input/output): `gpt-6.1-terra` $1.00/$5.00 (research, script check, maths check, shot plan),
`gpt-6-luna` $0.10/$0.50 (picture catalog and scout). Web search $10 per 1,000 calls. The
`gpt-5-mini` figures elsewhere in this file are from before the change.

Measured: maths check on an 18-scene script $0.0060; one `gpt-6.1-terra` call with one Wikipedia
search $0.0194. A full research run and the picture catalog are not yet measured on the new models.

Still to move: OpenAI shuts down `gpt-4o-mini` and `gpt-4.1` on 2027-01-14.

