# Scenivora

AI video creation for faceless YouTube creators. A creator describes a video, reviews an
AI-written narration script, generates an AI voice-over, and (in later steps) adds scenes,
music and a rendered MP4. The creator uploads the video to YouTube themselves.

## Status

| Step | Area                                   | State        |
| ---- | -------------------------------------- | ------------ |
| 1    | Auth, layout, projects, script         | Done         |
| 2    | Voice generation                       | Done         |
| 3    | Scenes and images                      | Done (planner, Commons, review, upload, AI images) |
| 4    | Background music                       | Done (suggested Commons tracks or upload, volume) |
| 5    | Render MP4                             | Done (1080p, local ffmpeg)  |
| 6    | Title, description, tags, publish      | Done (AI details, credits footer, downloads) |

All six wizard steps work. Connected YouTube channels get one-click upload (private or scheduled) and
a channel insights page (below).

## Requirements

- Ruby 3.4.12 (see `.ruby-version`; with rbenv: `rbenv install 3.4.12`)
- PostgreSQL running locally (developed against 15), with a role that can create databases
- ffmpeg with libass (for captions), H.264 and AAC: `brew install ffmpeg-full`. It installs next to
  any existing ffmpeg (keg-only) and the app finds it automatically at
  `/opt/homebrew/opt/ffmpeg-full/bin`. Set `FFMPEG_BIN` / `FFPROBE_BIN` to use another build. The plain
  `brew install ffmpeg` works too, but renders then skip burned-in captions.
- librsvg (`rsvg-convert`) for Teaching board videos: `brew install librsvg` (`librsvg2-bin` on Debian;
  the Dockerfile installs it). Its handwriting font, Kalam (SIL Open Font License), is in `vendor/fonts`
  and found through a generated fontconfig file (`Board::Fonts`), so nothing is installed system-wide.
- An OpenAI API key with billing enabled (see below)

## Getting an OpenAI API key

The app calls OpenAI to write scripts and Kokoro-82M on DeepInfra to narrate them.
Without a key, both features fail with a clear message in the UI. Everything else still works.

1. Create or sign in to an account at https://platform.openai.com.
2. Turn on billing: open **Settings → Billing**, add a payment method, and add credits.
   Requests fail with a quota error when the balance is empty.
3. Optional but recommended: set a monthly **usage limit** under **Settings → Limits**
   so a bug or a runaway loop cannot spend more than you expect.
4. Open **API keys** (https://platform.openai.com/api-keys) and choose **Create new secret key**.
   Copy it immediately. OpenAI shows it only once.
5. Put it in your local `.env` file (see **Setup**, step 3). `.env` is git-ignored, so the key
   stays on your machine. Do not paste the key into chats, issues or screenshots. If a key
   leaks, revoke it on the same API keys page and create a new one.

Cost estimates shown in the app come from the prices in the code (see **Pricing** below).
Check your OpenAI usage dashboard for the real charges.

## Setup

```sh
# 1. Install gems
bundle install

# 2. Create and migrate the databases (primary, queue, cache, cable)
bin/rails db:prepare

# 3. Create your local settings file and add your OpenAI key (see above)
cp .env.example .env
#    then edit .env and set OPENAI_API_KEY=sk-...

# 4. Create the development test user (test@example.com / password123)
bin/rails db:seed

# 5. Start the web server, the Solid Queue worker and the Tailwind watcher
bin/dev
```

Open http://localhost:3000 and sign in with `test@example.com` / `password123`, or sign up
with your own address. Then create a project, click **Generate script**, and once the script
is ready open the **Voice** step.

If port 3000 is taken, run `PORT=3100 bin/dev`.

### Keys and accounts

| Service           | Key needed            | Used for                                      |
| ----------------- | --------------------- | --------------------------------------------- |
| OpenAI            | `OPENAI_API_KEY`      | Scripts, scene planner, AI images, YouTube details |
| Wikimedia Commons | None                  | Scene images and background music             |
| Runware           | `RUNWARE_API_KEY`     | AI images with `IMAGE_PROVIDER=runware`, and the opening clip (prepaid; keep a balance) |
| DeepInfra         | `DEEPINFRA_API_KEY`   | Narration (Kokoro-82M). Also the FastWan opening clip engine (`deepinfra-fastwan-2-2`), once the account has a balance |
| Google            | `GOOGLE_OAUTH_CLIENT_ID`, `GOOGLE_OAUTH_CLIENT_SECRET` | Connecting YouTube channels (upload and insights) |
| Pixabay           | `PIXABAY_API_KEY`     | Optional, currently skipped                   |
| ffmpeg            | None (local install)  | Joining narration, rendering the MP4          |

Only `OPENAI_API_KEY` is required. Everything else in the pipeline is free.

### Environment variables

Development and test read these from `.env` (loaded by `dotenv-rails`). Production reads them
from the real environment. `.env.example` lists every setting.

| Variable             | Required | Default       | Purpose                                              |
| -------------------- | -------- | ------------- | ---------------------------------------------------- |
| `OPENAI_API_KEY`     | Yes, for AI features | none   | Authenticates every OpenAI request                   |
| `OPENAI_TEXT_MODEL`  | No       | `gpt-4o-mini` | Model used to write scripts                          |
| `OPENAI_DIRECTOR_MODEL` | No    | `gpt-5.5`     | The research before the script, and the Director that plans projects without research; `off` turns both off |
| `OPENAI_SCOUT_MODEL` | No    | `gpt-6-luna`  | The picture scout, a small search agent for scenes still without a picture |
| `IMAGE_PROVIDER`     | No       | `openai`           | Who makes AI scene images in drawn looks (`Ai::ImageGenerator::PROVIDERS`); Studio models name their own in `config/creation_models.yml` |
| `REALISTIC_IMAGE_PROVIDER` | No | `IMAGE_PROVIDER`  | Who makes AI scene images and thumbnails in realistic looks (photo, cinematic, vintage), `Ai::ImageGenerator.for_style`. It was OpenAI's gpt-image-1-mini (period clothing right where FLUX klein drew modern parkas), but OpenAI shut that model down on 2026-12-01; back on `IMAGE_PROVIDER` until gpt-image-2.6-flare is tested on scene pictures (Image studio uses it since 2026-12-04, $0.0285 an image) |
| `OPENAI_IMAGE_MODEL` | No       | `gpt-image-2.6-flare` | Model used for AI images when the provider is `openai` |
| `RUNWARE_API_KEY`    | For `runware` | none          | Authenticates Runware requests (prepaid account)     |
| `RUNWARE_IMAGE_MODEL` | No      | `runware:400@4`    | Model used for AI scene images when the provider is `runware` (FLUX.2 klein 4B, Apache 2.0) |
| `CREDITS_PER_AI_IMAGE` | No     | `5` (placeholder) | Credits charged per AI image                     |
| `FFMPEG_BIN`, `FFPROBE_BIN` | No | ffmpeg-full if installed, else `ffmpeg`/`ffprobe` on PATH | Which ffmpeg build to use |
| `PORT`               | No       | `3000`        | Port for `bin/dev`                                   |
| `PIXABAY_API_KEY`    | No       | none          | Enables Pixabay in scene image search (free account) |
| `DEEPINFRA_API_KEY`  | For `deepinfra` engines | none | Authenticates DeepInfra (FastWan opening clips, `Ai::DeepInfraVideo`) |
| `GOOGLE_OAUTH_CLIENT_ID`, `GOOGLE_OAUTH_CLIENT_SECRET` | For YouTube | none | The Google OAuth client that connects YouTube channels (`Youtube::Oauth`). While the Google app is in Testing mode, a login expires after 7 days; publish the app to keep them |

Production also needs `SCENIVORA_DATABASE_PASSWORD`, `RAILS_MASTER_KEY` and `APP_HOST` (the site's host
name). `SIGNUPS=closed` turns off sign-up. See [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md).

`.env` holds secrets and is git-ignored. Only `.env.example` (no values) is committed.
Changes to `.env` take effect when `bin/dev` is restarted.

### Processes

`bin/dev` runs three processes from `Procfile.dev`:

| Process | Command                       | Purpose                                 |
| ------- | ----------------------------- | --------------------------------------- |
| web     | `bin/rails server`            | The app                                 |
| jobs    | `bin/jobs`                    | Solid Queue worker (scripts and voices) |
| css     | `bin/rails tailwindcss:watch` | Rebuilds Tailwind CSS on change         |

Creating videos (research, script, storyboard, pictures), voices, AI images, music downloads, renders and YouTube details run in background jobs. If the `jobs` process is not running,
the page shows "Generating..." or "Starting..." until it starts.

## Using the app

1. **Sign up or sign in.** Signed-out visitors to `/` see the home page (and `/youtube` the YouTube page), with **Get started**
   (sign up) and **Sign in**; signed-in users get their projects there. Password reset emails are not sent through a mail service in
   development. Open `log/development.log` and copy the reset link from the email.
2. **New project** (sidebar: Projects, `/projects/new`), with **Video** and **Short** tabs. Pick the **type of video**
   (`VideoType`, stored as `settings["video_type"]`; projects from before types are documentaries):
   - **Documentary**: a true story, start to finish, with a hook and a turning point.
   - **Explainer**: teaches how or why something works, one idea at a time, ending on the answer.
   - **Countdown**: a ranked list counted down to number one (5 items up to 4 minutes, 7 up to 7,
     else 10).
   - **Motivation**: a real person's story, then the lesson said plainly to the viewer.
   - **Mystery**: an unsolved case, the known facts, then the theories, each attributed; ends on
     what's still unknown.
   - **Sleep story**: a calm, slow story with no hook or cliffhangers, ending softly (watercolour
     look, calm piano music).

   A type sets the script's structure and ending (`ScriptWriter`), what research looks for
   (`Ai::Researcher`; a type other than documentary is part of the research key) and the video
   type given to the YouTube details. It also sets the project's tone (`VideoType#tone`; no longer
   picked on the form; it steers the script and the render's music search). Picking one also picks
   its AI look and shows an example brief (`video_type_controller.js`); the user can change the
   look. Storyboard, pictures, voice and render are the same for every type.

   The form puts the idea first: **What's your video about?**, a prompt bar that glows while you type,
   with a character count (its placeholder is an example brief for the chosen type) and a
   **+ Notes** toggle inside it with two optional fields: **Story notes** (`instructions`: "Focus on
   the escape", read by the research and the script) and **Look notes** (`settings["look_notes"]`:
   "Cold and wintry, pale light", added to every AI image, opening clip and thumbnail prompt by
   `Scene#suggested_ai_prompt`, never to the research or narration; project 40's look note for its
   opening became the script's first words). The **Video | Short** tabs at the
   top of the form pick the format: Video is 16:9, 3 to 10 minutes; Short is 9:16, up to 3 minutes, as long as its script needs.
   Switching (`video_type_controller.js#format`) sets the hidden `video_format` field, shows only what
   that format has (`data-format-only`: the headline word, the intro, the Length row) and updates
   the run panel and estimate, keeping everything typed and picked. It also updates the address, so
   `/projects/new/short` (still a route) opens on the Short tab. **Setup** is three rows, Type, Length
   (Video only) and Look, each showing the current choice (the look with its sample picture and where the
   pictures come from) and opening its cards when clicked (one at a time). **Extras** are rows
   the same way. The form doesn't ask for a voice (since 2026-12-03): it's picked on the storyboard. The opening clip isn't a choice: every video has one (below),
   shown in the estimate. The AI thumbnail is made on Publish, from the video's title. The run panel follows the choices (the
   type, the number of scenes, the pictures, the narrator), then **Create video**. The **Look** row
   groups the looks into Photo & painting and Drawn & animated (Stickman,
   Whiteboard sketch, 2D cartoon, Anime style, Comic book, 3D animated, Clay animation, Pixel art;
   `Ai::ImageGenerator::DRAWN_LOOKS`), plus **Your own style**: a description of up to 200
   characters (`settings["custom_look"]`, look key `custom`) used as the style text, with the
   safety and face rules still added. **Pictures** is "Real pictures first" (archive photos, AI only
   for gaps) or "AI image for every scene" (`settings["image_mode"]` `ai_all`, 5 credits a scene).
   Picking a drawn look or your own style picks AI for every scene, and a photo or painted look real
   pictures first (`video_type_controller.js`); the user can change it, and the estimate follows.
   **Teaching board** (look key `board`, `Project#board?`, in the Drawn & animated group) is for maths
   explainers in the style of Khan Academy: no pictures at all. After the script, one call on the
   script's model (`Ai::BoardPlanner`, `OPENAI_BOARD_MODEL` to change it) plans what each scene draws,
   from a fixed set of pieces: writing, dice, coins, fractions, the two-dice outcome grid, circles on
   its cells, number lines, shapes (triangle, right triangle, rectangle, square, circle, with labelled
   sides and angles), graphs (up to three curves y = a·x² + b·x + c, and points), bar charts, fraction
   circles and dot arrays, each with a cue copied from the narration. Code checks the maths
   (`Board::Plan`: a wrong written sum, squares included, is dropped; a right triangle must fit
   Pythagoras and a triangle's angles add up to 180°; dice totals are added up and fractions
   simplified in code), lays the pieces out page by page (`Board::Layout`) and gives each scene a still
   of its finished board (`Board::Storyboard`, SceneImage provider `board`). The render draws each
   scene as it's narrated (`Board::Clips`, `Board::Animator`): every piece starts on its cue word in
   the voice's word timings (`Board::Cues`), and the camera scrolls to a new page when the lesson moves
   on. Frames are SVG made into PNGs by `rsvg-convert`, at most 15 drawing states a second, rendered
   in parallel. No picture search, AI images or opening clip; an AI picture made by hand for one scene
   is a whiteboard sketch (`Project#image_look`).
   **Shorts** (`Project#short?`, picked as the video format, stored as `settings["format"]` with
   `target_length_minutes` 1; project cards and step headers say "Short" instead of the minutes): the script
   decides its length, up to 170 seconds of words (`Project::SHORT_MAX_SECONDS`, under YouTube's 3 minutes;
   until 2026-12-01 a Short was about 50 seconds), cut back only past that, never 10% over, with
   `ScriptWriter::SHORT_RULES` (as long as the idea needs and no longer, hook in the first sentence, one
   idea, a punchline at the end, paragraphs of 10 to 18 words); its scenes split at about 15 words
   (`StoryboardScenes::SHORT_WORDS_PER_PIECE`), so the picture changes about every 6 seconds rather than
   10, and the estimate counts up to 30 AI images (`Project::SHORT_SCENES`); AI pictures are portrait (1024×1536) and the animated opening is made
   portrait; the render is 1080×1920 (`Project#frame_size`, `Media::Ffmpeg.new(width:, height:)`),
   where pictures near 9:16 fill the frame and wide archive photos show whole over a blurred copy;
   captions are bigger and sit about a quarter up, with the hook title lower from the top, clear of
   YouTube's buttons; the thumbnail is 720×1280; Render and Publish show the video in a tall player.
   Extras (settings on the project, each paid in credits when made):
   - AI images aren't an option: every scene with no fitting real picture gets one while the
     user's credits last (no cap; about $0.001 each on Runware).
   - **Opening clip** (every video, long or Short, since 2026-12-01; a choice on the form before): a
     5-second AI clip that replaces scene 1's picture (`Project::HOOK_MAX_SECONDS`), on
     `Project::HOOK_ENGINE_KEY` at `Project::HOOK_QUALITY`: since 2026-12-04 MiniMax H3 Lite on Runware at
     480p, $0.0625 measured on project 50 (Runware's 50% promotion; $0.125 at list). FastWan 2.2 on DeepInfra
     ($0.0225 at 720p, text only, always 5 s; in the `opening` list of `config/creation_models.yml`, kept out of
     Video studio, `CreationModels.find_video`) is the engine to switch back to once the DeepInfra account
     has a balance: its first real call answered "You need positive balance". It was Wan 3.0 at $1.00 a clip
     until 2026-12-03. Scene 1 is kept under 4.5 seconds of narration, half a second inside the clip
     (`Project::HOOK_MARGIN_MS`, `Project#first_scene_max_ms`): a longer first paragraph is split at a sentence, else a comma, else a
     word (`StoryboardScenes` `first_max_ms`), so the voice never outlasts the clip. If the measured voice
     still runs longer, the render slows the clip to fill the scene, up to 1.6×, instead of freezing its
     last frame (`Media::Ffmpeg#video_clip` `stretch:`). The clip is in a look the app picks (`Project#ai_hook_look`): a drawn video's own look; else
     painted when scene 1 is about a real person (so it can't pass as real footage of them); else your
     own style when the video has one; else cinematic. `GenerateHookJob` turns the scene's plan into a shot with AI Enhance and makes the clip,
     never by animating a real photo, then shows a frame from its middle to the AI picture check
     (`Media::Ffmpeg#frame_at`, `Ai::AiPictureCheck`, told the clip's look); a clip that fails isn't used:
     its credits come back, scene 1 keeps its picture, and the clip waits in scene 1's swap panel, since the
     check is sometimes wrong (project 49's "nothing modern"). A revered figure's scene (Islamic topics) gets no clip. When the
     clip can't be paid for or fails, and scene 1 shows no real picture (none, or the filler shown while
     waiting), scene 1 gets its AI image instead (or a note when credits are short). A picture the user picks
     while an AI image or the clip is being made stays picked: the new one waits in the swap panel, and the
     scene says "Your AI image is ready in the swap panel" (`SceneImage#select_unless_changed!`). The storyboard shows it while it's made;
     the render plays the stored clip. A realistic clip shows a reminder about YouTube's
     synthetic-content label.
   - **AI thumbnail:** one 16:9 image (1280 × 720, no text) in the video's look (or the Islamic
     depiction rule) (`GenerateThumbnailJob`, `ai_thumbnail_image`), made from Publish with
     **Make AI thumbnail** once the YouTube title exists (it's in the prompt), and downloadable there.
   The panel beside the form shows a live estimate: free steps, then the most the run can cost (an
   AI image for every scene of the chosen length, about 6 a minute, if no real picture fits any;
   the hook), against the balance. The project opens on its storyboard straight away, which shows the
   progress (about 5 to 10 minutes; measured 8.5 minutes for a 3-minute video with 21 scenes):
   researching and writing the script, finding and checking a picture for each scene, and
   starting AI images where no real picture fits. **Recent projects** (Projects > Recent projects,
   `/projects`, where signed-in users land) lists every project; each card shows the four steps
   and links to the next one. Filter the list with All, In progress or Rendered.
   The four step pages (Storyboard, Voice, Render, Publish) share a studio-style header
   (`projects/_step_header`: the video's type and length, its title, status and the step bar).
3. **Storyboard.** One card per scene (one short paragraph of narration, one picture), with a strip
   of every scene's picture above them to jump down a long storyboard. Edit a
   scene's narration (it saves as you type), **Delete scene**, swap, upload or generate an AI image
   for its picture (tabs: Commons, Videos, AI generate). A scene showing an AI picture or clip
   carries only its AI badge. A bar pinned under the top bar as you scroll says whether every scene
   has a picture (its buttons are disabled until then) and holds:
   - **Choose a voice** (`scenes/_voice_picker`, `modal_controller.js`): a pop-up with all 28 voices,
     each with ▶ to hear its shipped sample (free) and **Use this voice** (`ScenesController#narrator`,
     `settings["voice_name"]`). The button then shows "Voice: Coral". Storyboard projects have no Voice
     step (Storyboard → Render → Publish, `ProjectsHelper#wizard_steps`).
   - **Finish my video** (`ScenesController#finish`, `FinishVideoJob`), disabled until a voice is chosen:
     approves the storyboard, makes the narration in the chosen voice (`Project#narrator`; a ready voice
     from this script in that voice is kept, another voice is made again), confirms it, adds the
     first hand-picked music track for the tone (none when you removed the music) (`config/music.yml`, `Media::MusicPicks`; Commons
     search only when there is none), renders, and writes the YouTube details when there are none
     yet (about $0.0003). The rest is free. The storyboard shows the three steps
     while it runs (Voice and Render refuse changes meanwhile), then "Your video is ready" with **Go
     to Publish**, or the reason it failed with **Try again**. It waits for AI images still being
     made. A note says when the video ended up with narration only.
   - **Rewrite storyboard**, a quiet link (with a confirmation), which writes a new script and
     storyboard for the same brief (the research is reused).
   Scene times are estimated from the words until the voice is made.
4. **Voice.** A card per voice with a play button for its sample (`voice_sample_controller.js`,
   which plays it at the chosen speed and moves the card's waveform; a voice with no sample yet
   shows **Play**, which makes one and plays it). The speed slider (0.8x to 1.4x; a new narration starts at 1.1x, a Short's at 1.3x) sits in the
   narrator panel. The narration is free during early access. Pick a voice and click
   **Generate voice**. The narration is voiced one scene at a
   time, with live progress ("Generating part 2 of 30..."). **Confirm voice** times every scene
   from its own part and opens Render. Editing the storyboard afterwards sends the project back to
   the storyboard, and the voice must be made again.
5. **Render.** Optionally pick background
   music in the top card: a suggested free track (hand-picked for the video's tone first, then Commons search) or
   your own upload, with its volume (default 18%, up to 50%;
   the slider saves as you let go). Choose whether to burn captions in (on by default), then click **Render video**. The
   MP4 (1920x1080, H.264, AAC, −16 LUFS) is built on this machine with ffmpeg, with progress shown
   live under the button; the music card stays visible but can't be changed meanwhile. Once the
   video is rendered the music card is hidden; **Change** in the Music box brings it back
   (`?music=1`) for a re-render, and **Done** hides it again. Below, **Result** shows the video
   with **Go to Publish →**; its downloads and YouTube details live only on Publish. While a
   re-render runs, the current video stays there. A failed re-render keeps the previous video.
6. **Publish.** Watch the video; **Downloads** lists the MP4, the AI thumbnail (**Make AI thumbnail**,
   one AI image's credits; **Make another** replaces it), the
   frame thumbnail and the captions (.srt, to upload in YouTube Studio under Subtitles). Click
   **Write details** for an AI title, description, tags and category (the title and description
   show their character counts). Edit them, **Save details**, then either **Copy all details** and
   upload to YouTube yourself, or use **Upload to YouTube** (`YoutubeUploadsController`,
   `UploadToYoutubeJob`, `Youtube::Uploader`): pick a connected channel and **Private** or
   **Scheduled** (a time at least 15 minutes ahead, entered in your own time and sent as UTC by
   `youtube_upload_controller.js`), and whether it has altered or synthetic content (unticked means
   No; it starts ticked, with the reason, when the video has AI pictures or an AI clip). It's never public and not made for kids. The
   video goes up as a resumable upload with the title, description, tags and category, then the
   AI thumbnail (else the frame); a Short's thumbnail is left to YouTube, which only takes one after
   processing. Captions aren't sent (that needs the wider `youtube.force-ssl` login). Progress
   shows on the page (`settings["youtube_upload"]`), then a link to the video in YouTube Studio.
   Free; YouTube allows 100 uploads a day. A video already uploaded goes up again only after
   "Already uploaded (link). Upload a second copy?" (the form sends `again=1`). Hand-edited tags are
   refused with `<` or `>` or over 500 characters in all, and cleaned again before upload. After a
   storyboard edit Publish says the video is out of date and sends you to render again (free). A link
   goes back to Render to change the voice, music or captions.

**YouTube channels** (sidebar, `/youtube`): **Connect a channel** signs in with Google
(`YoutubeChannelsController#connect` and `#callback`, `Youtube::Oauth`, scopes `youtube.upload` and
`youtube.readonly`); the refresh token is stored encrypted (`YoutubeChannel`, Active Record encryption).
Several channels can be connected; a channel is removed with its login revoked unless another uses it.
Each channel's page (`/youtube_channels/:id`, `Youtube::Insights`, cached for an hour) shows its lifetime
totals and, for 7, 28, 90 or 365 days, views by day, Shorts against long videos, where views come from,
top videos, recent uploads, countries, ages and genders. YouTube's analytics arrive two to three days
late, and impressions and click-through rate aren't in its API.

The app uses a dark theme only. Colors are set in `app/helpers/application_helper.rb` (form
fields and buttons) and in the views.

## Tests and checks

```sh
bin/rails test        # 391 tests: models, services, jobs, controllers, auth flows
bin/rubocop           # style (rubocop-rails-omakase)
bin/brakeman          # security scan
bin/ci                # all of the above, plus setup, importmap audit and seeds (Rails 8.1 local CI)
```

The tests never call OpenAI, Wikimedia or ffmpeg, so they need no API key, network or ffmpeg:
the providers, downloads and ffmpeg are replaced with fakes.

## How it works

### Data model

- `User`: Devise account, `credits_balance` (placeholder, shown in the top bar).
- `Project`: brief (`prompt`), optional `instructions`, `tone`, `target_length_minutes`, `status`
  (`draft → script_ready → scenes_ready → voice_ready → media_ready → rendering → rendered` for
  storyboard projects; see "Create video" below), and `settings` (JSON):
  `settings["production"]` holds the Create video step, `settings["storyboard"]` marks a
  storyboard project, `settings["research"]` the research, and `settings["ai_voice"]` is true
  after narration is generated, so the description can say "Narration is AI-generated".
- `Script`: versioned narration text, one paragraph per scene. Storyboard edits update the latest
  version in place; Rewrite storyboard adds a new version.
- `AudioTrack`: the voice track for a project (`kind: voice`). Holds the voice name, speed,
  status (`pending → processing → ready | failed`), duration, the error message, the MP3
  attachment (Active Storage), `script_digest` (the fingerprint of the script it was made from), and
  `timings` (each narration part's text, start and end, for captions).
- `VoiceSample`: one cached sample per voice name, used by the voice picker.
- `AudioTrack` (`kind: music`): the background music track: title, credit, license, source,
  volume (0–50%), duration and the audio file.
- `Scene` / `SceneImage`: timed scenes, their planner output (`plan`), and image candidates
  (Commons links, uploads, or AI images in Active Storage), one of them selected.
- `Project` also holds the rendered `video` and `thumbnail` (Active Storage), `render_error`, and
  the YouTube details (`yt_title`, `yt_description`, `yt_tags`, `yt_category`).
- `CreditTransaction`: every change to a user's credit balance.
- `ApiUsage`: one row per paid API call batch (provider, operation, units, estimated cost).
  Operations: `research`, `fact_check`, `script`, `voice`, `director_plan`, `scene_plan`, `image_check`, `picture_scout`, `period_look`, `cast_notes`, `script_check`, `ai_image`, `ai_image_check`, `metadata`
  (older projects may also have `candidate_rank`, from a relevance check that was replaced by scoring in code).

### Create video

Before anything runs, a new topic must have at least one real-looking word (`TopicText`, in code, no
AI call): keyboard mashing like "asdkjhqwe" is refused on the form, while names, acronyms, years and
topics in other scripts go through.

`ProjectsController#create` (and **Rewrite storyboard**, `ScenesController#rewrite`) call
`Project#start_production!`, which enqueues `ProduceVideoJob`. It runs, saving each step in
`settings["production"]["step"]` (`writing → pictures → ai_images → done`, or `failed`) and
refreshing the storyboard page:

- **Media first** (a long video of real pictures, `Project#media_first?`): `ScriptWriter#research`
  researches the topic, then `PictureCatalog#build` gathers the pictures of the research's Wikipedia
  articles and their Commons categories (at most 240, taking turns between articles) and the clips
  filed with them (at most 12, titles sharing a word with the article), and `Ai::MediaCatalog` looks
  at each one (16 small previews per call, 6 calls at once) and says what it shows, its year and kind,
  and whether it is usable. The model copies each file's title back; a description whose title isn't
  its picture's is dropped (project 22 had moved descriptions onto the neighbouring picture). Titles
  are compared without accents, and one may hold the other's first 16 letters, so "Fuertes.jpg" or
  "Roderic" still count (an exact check dropped 76 of project 56's 240 pictures). The
  catalog is kept in `settings["catalog"]` and reused while the research is the same. Shorts and
  all-AI videos skip it, and any older catalog is dropped. If the catalog fails, the video is made
  as before.
- `ScriptWriter` writes the script (below), one short paragraph per shot, toward the catalog's
  pictures when there is one.
- `StoryboardScenes` lays the paragraphs out as scenes (a paragraph over 45 words is split at
  sentences), timed from their words at 150 per minute; `settings["storyboard"]` marks the project.
- `PictureCatalog#assign` (media first): `Ai::ShotPlanner` gives each scene the catalog picture or
  clip that shows it, used once per video, the strongest (footage, action, real moments) in the
  scenes of the first 30 seconds. It sees each file's title as well as its description and takes
  exact matches only (the paragraph's own person, place or event, in its era; at most 3 maps, none
  with non-English writing). A scene with no exact match is left for the search, then an AI image:
  told to fill every scene, it gave project 56 another battle, a later king's court and three Arabic
  maps. The scene's other picks wait in its swap panel; it is marked checked
  with the note "From the video's picture catalog".
- `FindSceneImagesJob` plans, finds, checks and reviews a picture for each scene (see below). A
  scene already showing its catalog picture is not searched or checked again.
- AI images start for up to 15 "AI image suggested" scenes, hook scenes first, while the user's
  credits last; a note says how many are left.

Storyboard projects run storyboard (`script_ready`) → approved (`scenes_ready`) → voice confirmed
(`voice_ready`) → `rendering` → `rendered` (a first render that fails leaves `media_ready`). Editing or deleting a scene
(`StoryboardScenesController`) rewrites the script from the scenes, estimates the times again,
unconfirms the voice and returns the project to the storyboard. The voice is generated one
paragraph (scene) at a time, so confirming it gives each scene its measured time. A paragraph split
into several scenes (one over 45 words, or an opening cut to fit the opening clip) shares its part:
each scene starts when its first word is spoken (`Project#time_scenes_from_voice!`). Scaling the
estimates instead had put project 56's pictures up to 3 seconds off their sentences. Projects made
before the storyboard keep the old order (script → voice → scenes).

### Script

`ScriptWriter`:

**Maths and logic check** (`Ai::LogicCheck`, one `gpt-6.1-terra` call, $0.006 measured on a 2-minute
script): a script that argues with odds or percentages has each claim worked out again, with or
without research, and wrong paragraphs rewritten. When research or a check can't run, the storyboard
says so.

1. **Research first** (`Ai::Researcher`, `gpt-6.1-terra` with up to 6 searches; about $0.03 on the retired `gpt-5-mini`, not yet measured on this model). First
   `Ai::NichePicker` (one gpt-4o-mini call, about $0.0001) sorts the brief into one niche of
   `config/research_niches.yml` (`ResearchNiche`: finance, health, history, science, nature, sports,
   crime, entertainment, travel, or general when none fits or the call fails). The research then
   searches only the 5 base sites (Wikipedia, Britannica, Reuters, AP, BBC) and that niche's own (at
   most 5), so never more than 10: a finance Short had been researched on ESPN and History.com. Only
   those sites count as a fact's sources; how many came from each, and from elsewhere ("outside"),
   is saved with the research (`settings["research"]["niche"]` and `["sources"]`). It looks for the
   brief and its instructions, and returns up to 20 dated facts with the pages that state them, checked article
   titles, up to 25 showable "visual subjects" (people, places, ships, buildings, documents),
   uncertain claims and whether the brief's own story holds up.
2. **Fact check** (`Ai::FactChecker`, about $0.01): the text of the 3 Wikipedia articles the facts
   cite most is fetched (`Media::WikipediaText`, free) and the small model compares each fact with
   it, quoting the sentences it relied on. Code confirms each quote is really in the article and
   holds every number of the fact. A fact stays a fact when the article confirms it (in the
   article's version if the model got it wrong) or two independent sources state it; one with a
   single source moves to "uncertain" ("Not confirmed by two sources: ..."), and one the article
   contradicts is dropped. If the articles or the check fail, the facts are kept unchecked. The
   counts are in `settings["research"]["check"]`. Research and check take about 1.5 minutes.
   Project 40's research, before the check, said Henry Tandey was born in 1877 and died at 100.

   The research is saved in `project.settings["research"]` and reused while the brief and
   instructions stay the same, so **Rewrite** doesn't pay for it again. The storyboard points out
   any number in the narration that the research doesn't give (`Project#numbers_not_in_research`).
3. **Script from the research** (`OPENAI_SCRIPT_MODEL`, defaulting to the Director's `gpt-5.5`):
   the usual rules (hook in the first 15 seconds, a turning point, sized for the narrator's measured
   reading speed: 155 words a minute, 170 for Coral, `Project#words_per_minute`,
   plain narration only), plus: only facts from the research, uncertain items attributed, a
   visual subject named in every paragraph, no abstract "legacy" paragraphs, and the story the
   brief asks for. The prompt gives a word range (90-110% of the target); a script over 110% is
   cut to length: the same model lists which numbered paragraphs can go, least important first
   (never the opening or the ending), and `ScriptWriter#cut_paragraphs` removes them in
   that order until the script is at its target. Asking the model to rewrite it shorter barely cut
   anything (775 to 765 words).

   **The opening** of a long video (every type but the sleep story) follows
   `ScriptWriter::OPENING_RULES`: the first sentence is the hook (the most surprising fact, the
   story's biggest moment or the result the viewer came for, said straight out), never a question,
   a definition, background, a greeting or "imagine"; within 15 seconds the video says what it gives
   the viewer; by 30 seconds a first payoff and one open question; definitions after that; and
   paragraphs of 8 to 15 words for the first 30 seconds, so the picture changes every few seconds.
   The first paragraph is the hook alone, one sentence short enough for scene 1 (11 words at 155 a
   minute), and the opening never names its parts ("this video", "the open question is").
   Project 45 opened on a question and four paragraphs of definitions and was watched 8% on average;
   projects 51 to 55 all opened on "Why does ...?". The code checks the first sentence too
   (`weak_opening?`: a question or a stock opener, a first paragraph too long for scene 1, or the
   opening naming its parts) and, when it fails, has the same model rewrite only
   the opening once (about $0.005); a rewrite that is still weak keeps the draft.
   **Then the script is checked against the research** (`Ai::ScriptCheck`, one `gpt-6.1-terra` call): each
   paragraph with a detail the research doesn't give, an uncertain item said as plain fact, two people
   (or an actor and the role they played) mixed up, or a mystery the research doesn't raise is rewritten,
   and every other paragraph stays word for word. Project 58 said Nichelle Nichols would leave "after
   season one" (unconfirmed) and ended on "what did King say to Uhura?". Fixes that would weaken the
   opening are undone. What was fixed is kept in `settings["script_check"]`; if the check fails, the
   script is kept as written.
4. If research or the strong model fails, or the Director is `off`, `Ai::TextGenerator`
   (`gpt-4o-mini`) writes from the brief alone, as before.

It saves the next `Script` version and records `research`, `script` and `script_check` usage. Later, the scene
plan reads the same research (and the pictures found in its articles) instead of searching again.

### Scene images (step 3)

**Create scene** offers two modes:
- **Real photos first** (default): free Wikimedia pictures, each checked by AI, with an AI image
  suggested where nothing real fits.
- **AI images for every scene**: no searching; every scene is marked "AI image suggested".

`FindSceneImagesJob` (real photos first) runs in this order. The slow network work runs a few at a
time (`ConcurrentWork`): the articles' pictures are fetched 5 at a time (`CachedArticleImages#prefetch`;
10 articles took 81 s one by one, 13 s this way), the scenes' searches 4 at a time (results saved in
scene order; 6 scenes from 17–25 s to 5 s, the same candidates), and the picture checks 4 at a time
(answers applied in scene order, so a picture two scenes chose goes to the first and the second is
checked again without it; an out-of-credit answer stops new checks), and the picture scouts 4 at a
time, each with its own scout (their finds checked in scene order; a picture an earlier scene took is
skipped). Each step's time is recorded
(`Project#time_step!`, `settings["timings"]`) and shown in Admin › Projects.
1. Splits the confirmed narration into scenes of about 10 seconds (`NarrationScenes`, no API calls).
2. **The plan.** A project researched before its script (every **Create video** project) is planned
   by the cheap planner (`Ai::ScenePlanner`, `gpt-4o-mini`, under a cent) from that research: its
   facts, checked article titles, visual subjects and a few pictures from each article. It may only
   name the research's articles; others are dropped. The research facts are saved in
   `project.settings["facts"]`. A project without research is planned by **the Director**
   (`Ai::Director`, one call with `OPENAI_DIRECTOR_MODEL`, about $0.26), which first researches the
   real history on Wikipedia with OpenAI web search (at most 8 searches), and whose article titles
   are checked against Wikipedia (`Media::WikipediaTitles`, free). If the Director fails, or every
   scene will be an AI image, the cheap planner plans from the narration alone. A plan writes search queries per scene, whether it
   prefers video, and what the viewer should see. It also names up to 6 exact English Wikipedia articles for the
   topic (saved in `project.settings["articles"]`) and 0-2 per scene (in `scene.plan["articles"]`).
   If planning fails, the scenes ask to retry and nothing is searched.
3. **Article library** (`Media::ArticleLibrary`, free): fetches, once per video, the pictures used in
   each named Wikipedia article (`Media::WikipediaArticleImages`) and the photos in the article's
   Commons category and its subcategories (`Media::CommonsCategoryImages`: the category comes from
   the article's Wikidata item, P373, and is searched with `deepcategory:`). The category is usually
   several times bigger than the article ("Great Molasses Flood" shows 6 pictures; its category holds
   24, including the City of Boston Archives photos). Before the category come the photos Commons
   tags as depicting the article's subject (structured data, `haswbstatement:P180=Q…`, provider
   `commons_depicts`): that exact person, ship or place, whatever the file is named. They score
   `CandidateScore::DEPICTS_POINTS` extra, enough to reach the picture check by themselves; a photo
   decades after the scene still loses its late penalty. Keeps free-licence photos only, dedupes them and
   keeps up to 300. Titles that don't exist are skipped with a log line. Free licence means one that
   allows a monetised video (`CommonsSearch::ALLOWED_LICENSE`): public domain, "No restrictions"
   (Flickr Commons archives such as the Library of Congress), CC0, CC BY and BY-SA in any version or
   national port (the German Federal Archives are "CC BY-SA 3.0 de") and the UK Open Government
   Licence; never NC, ND or GFDL-only. At the end of a run, how many scenes each source filled is
   saved in `settings["picture_sources"]` (e.g. `{"wikimedia_commons" => 13, "filler" => 3,
   "needs_ai" => 1}`) and logged.
4. Builds each scene's pool of up to 12 images, shared between its own articles' pictures (6, those
   sharing the most words with the scene first), Wikimedia Commons keyword search (4) and other
   library pictures sharing words with the scene (2); places one source can't fill go to the others.
   The keyword search always runs the planner's first query (2-4 words, written the way archives
   label photos), the other queries while the pool is short, then broader forms
   (`Media::QueryVariants`) that keep the subject's name, the year and at least 2 words. Server
   errors are retried. The first 2 scenes (the hook) and scenes marked `prefer: video` also look for
   video (360p or better): first in the Commons categories of the scene's articles, then with the
   planner's own queries, where the title must share a real word with the query.
5. **Scoring** (`Media::CandidateScore`, free, no AI): first drops joke edits, parodies and fan art
   (`CandidateScore.not_real?`, from the name, description and categories: an emu-headed general
   "humorously edited ... to parody the Great Emu War" once passed the picture check; the scout's
   finds are dropped the same way), then scores every candidate from what Wikimedia says
   about it and keeps only the best 4 that score at least 6 (`MAX_CHECKED`, `MIN_SCORE`), so the paid
   picture check sees fewer, better pictures. Points for words the scene's search terms, names and
   visual intent share with the file name (worth most), categories and description; for coming from
   the scene's own article (the first article most); for a date within 3 years of the scene's year;
   and for being the file the plan names. Points off for a photo taken 20+ years after a historical
   moment (little for a later portrait of a person, nothing when the scene speaks of today) and for
   maps, logos, stamps and the like unless the scene asks for one. Words in most of the video's
   pictures (the topic's own name) count for little. Near-copies in a numbered series
   ("..._aerial_01", "_02") count once. Tested offline on 78 scenes of three projects: the picture the
   AI check had approved was in the kept 4 for 14 of 19 scenes (11 with the old order), and the
   check's previews fell by about 45%.
6. **Picture check** (`Ai::ImageVerifier`, one call per scene with up to 6 small previews, ~$0.002 per
   scene; if that call fails, the first 3 are checked alone): looks at the pictures and keeps one only if it shows the scene's actual subject in the right
   era, without large watermarks or burned-in text. A kept picture is marked **✓ Checked**. If none
   passes (or nothing scored high enough), a scene about a real subject is marked **AI image
   suggested**, so nothing unchecked reaches the video, while a mood scene (planner subject type
   `abstract` or `generic_scene`) gets filler footage instead (below). If the check itself fails, the
   scene is marked for manual review.
7. **Picture scout** (`Ai::PictureScout`, `OPENAI_SCOUT_MODEL`, default `gpt-6-luna`, about 1-2
   cents a scene): each scene still without a picture (at most 10 per run, hook scenes first) gets a
   small search agent. It has three tools: a Commons search, an article's pictures and Commons
   category, and a look at up to 6 previews. It searches with short archive-style queries, looks
   before choosing, and has at most 6 model calls. It may only choose a picture it found and looked
   at, and its choice still goes through the picture check. Scenes it finds nothing for keep their
   AI suggestion.
8. **Filler footage** (`Media::Fillers`, free): a fixed, hand-checked list of mood clips from
   Wikimedia Commons in `config/fillers.yml` (night sky, sea, clouds, landscape, fire, rain, forest,
   city, harbour, mist), all public domain or under an accepted licence. The clip is picked by the
   scene's words ("sailed" → sea, "legend" → mist, "war" → fire; calm clouds or mist otherwise),
   without repeating a clip while others are left, and with no modern city footage in a video whose
   brief, scene or research names a year before 2000. Mood scenes keep their filler (badge
   **Filler**). Scenes waiting for an AI image show a filler meanwhile, so the storyboard has no gaps
   and can be approved before every AI image is made; the AI image replaces it when generated.
   Scenes whose planning failed stay empty, so the retry message shows.

If the AI provider's account runs out of credit, the run stops (`Ai::OutOfCredits`) instead of
keeping unchecked pictures, and **Create video** says so. Runware also holds money for every request
still running (about $2 for a clip), so a low balance turns new ones away with "currently reserved for
requests in progress": images and clips wait and try again, as when Runware is busy
(`Ai::ImageProviders::Runware.busy?`); project 51 lost its clip and two AI images to it before.

A picture is used once per video, whichever source it came from, and two files of one picture count as one: by
caption, or by a free visual fingerprint of the preview (`Media::ImageFingerprint`, 256 bits, the same picture
within 24; project 48 showed the abdication document twice, as two files with different names and captions), except that a scene about a real
person may show one of their photos again 5 or more scenes away (`FindSceneImagesJob::PERSON_REUSE_GAP`),
and only when none of their unused photos fits (one more check among those first, about $0.002; project 50,
a Short, showed two of Buffett's photos twice each): their real photo twice beats an AI stranger with their
name. The picture check (`Ai::ImageVerifier`) judges a picture by the narration and treats the planner's
description as a suggestion: a real period photo of the scene's own person, place, unit or event fits even
when it shows another moment. It rejects a person at a clearly different age than the scene (project 50
used Buffett as a baby for "Buffett took control of the company") and a place in another country (a 1962
Italian factory and an English mill stood in for Berkshire's mill in New England). Footage from an
article's Commons category must name the article or share words with the scene's queries: the category
search reaches every subcategory, and Berkshire Hathaway's holds its railway (freight trains in Seattle
were offered for eight scenes about Buffett).
In an ordinary video the planner may mark a scene `no_face`/`no_figure` only when the topic, narration
or picture idea names a revered figure (`Ai::ScenePlanner::REVERED`); project 42's planner hid Simo
Häyhä's face, and five real photos of him were thrown out. A video whose topic is about a revered figure
is never relaxed. The rule is also decided in code (`Project#required_depiction`, from the prompt,
instructions and research facts): `no_figure` when they name a prophet ("the Prophet", "Prophet Musa", ﷺ,
"(SAW)", "Hazrat Musa", "Nabi Isa", or a prophet's story without the word: "Story of Musa and Pharaoh",
"Yusuf and his brothers", "Noah's Ark"; `Project::PROPHET_STORIES`), `no_face` for the Sahaba, the Ahl al-Bayt and
the Islamic saints (awliya: Abdul Qadir Jilani, Data Ganj Bakhsh, Rumi; `Project::AWLIYA`; Christian saints
and scholars such as Imam Abu Hanifa are shown normally) (full names, in any mix
of ibn, bin and al-: "Khalid Bin Walid", "Hamza ibn Abdul-Muttalib", "Omar bin Khattab"; and Hazrat,
Sayyiduna or "(RA)" on their own), so "Omar Sharif", "Muhammad Ali", "Hasan Ali", "Mansa Musa" and "Ibrahim Lodi" stay normal. `Scene#depiction` takes the strictest of the scene's rule, the planner's and this one, so a
Companion's video hides faces even when planning fails or the planner calls it normal.

Scenes waiting for an AI image are generated one by one (AI generate tab); Create video already makes AI
images for scenes with no picture, so there's no "generate all" (removed 2026-12-05). Pictures you pick,
upload or generate are marked as your choice and are not re-checked.

**Storyboard page, kept short (2026-12-05).** One counts line ("18 scenes · 1:22 · 3 free · 15 AI · 2 need
an image"); a card names its picture's source only when it differs from most scenes; the status bar has
one line of instructions and shows work in progress (finding images, the opening clip, the AI thumbnail)
as small labels; the picture panel's licence note is behind "ⓘ Licences"; no status badge next to the
title. Messages across the app are pop-ups in the top-right corner (`layouts/_toasts`, `shared/_toast`,
`toast_controller.js`): notices fade after 6 seconds, alerts stay until closed. The storyboard's notes and
failures (opening clip, thumbnail) are pop-ups with a key, so once closed they don't come back on refresh.
A provider's billing error ("Insufficient credits… top up your balance") is never shown to users: it
reads "this engine isn't available right now" (`Ai::Error.for_user`) and the real message goes to the log.

**Review.** The Scenes page lists each scene as a card: thumbnail, source badge, license, credit and
narration, with **Swap image**, **Upload** and **Remove**. **Swap image** opens the side panel for that
scene, showing its candidates (click one to select it) and a free Commons search box. Uploads accept
JPEG, PNG or WebP up to 10 MB. **Approve scenes & continue** is enabled once every scene has an image;
it sets the project to `scenes_ready` and opens the Render step. A scene waiting for an AI image shows
filler footage until the AI image is made, so it doesn't hold approval up.

**AI images.** The swap panel's **AI generate** tab lets you describe an image and generate it for
credits (`CreditPricing.ai_image`, a placeholder of 5 until pricing is decided). Credits are charged
when you click **Generate**, and refunded automatically if generation fails or the scene is deleted while it's
being made: the charge is kept on the scene (`ai_credits`), and whoever moves it off "generating" gives it
back once (`Scene#refund_ai_image` on delete, `GenerateSceneImageJob` on failure, which drops a job whose scene
is gone). While a project is busy (`Project#working?`: Create video, Finish my video or a render), editing,
adding or deleting scenes, changing a picture, Rewrite, Approve, Finish, Generate all and finding pictures again
are refused with the reason (`Project#busy_message`); Rewrite and Approve also wait for AI images and the
opening clip (`Project#busy?`). Create video checks for a run already going under a row lock, so a double
click starts one, and gives the run an id (`settings["production_run"]`, passed to `ProduceVideoJob`): a run
that isn't the latest stops at once, and the same run started again after a worker restart skips the script
and scenes it already made, so they aren't paid for twice. Its opening clip and thumbnail are made once per
run too. A worker that dies mid-job leaves its job failed in Solid Queue, never run again, so the step would
show for ever and the busy guard would lock the project: the storyboard and render pages
(`Project#recover_stopped_work!`) turn a step with no live job (`JobQueue.live_for?`) and no change for two
minutes into a failure with **Try again**, and give back the credits of stopped AI images and opening clips
once. Try again after a failed Create video goes on with the same run (`start_production!(resume: true)`),
so the script isn't written again. The prompt is short and led by
the scene's own shot: the planner writes one camera shot per scene (its size, one subject and what it does;
mostly close-ups and medium shots, a wide shot at most once in three, a crowd only when the narration is about
many people), and code drops ideas no model can draw ("symbolizing his reign", "a symbolic representation
of", `Scene::VAGUE_CLAUSE`). For a story set in the past an era tag follows (`Scene#period_for`; none for a shot of today, "a modern
office building", whose picture check isn't told the era either; `Project#period_look`, at most
20 words from `Ai::PeriodLook`: the country and years and what anyone in view wears, then "Nothing modern.",
and "No guns in view" for a story about fighting); for one set today, the narration as context; drawn looks
get neither; then the look notes. A shot with nobody in it (an object, a building) says "No people in
view" and drops the era's clothes (`Scene#without_people`); a shot of a real person never does. Each
real, named person gets the same looks in every picture: `Ai::CastNotes` writes once per video, from the
research, how each looked at the time (only sex, age, ethnicity and skin colour: asked for hair and a
telling feature, the model gave Martin Luther King Jr. glasses; `Project#cast`, with the other
names the scenes use, such as "King" or the role "Uhura"), and `Scene#with_looks` puts those words in brackets
right after the name the shot uses; the picture check gets them too (`Scene#people_notes`). Only people
and other names that the topic, research or scenes actually write are kept (the model once added "Producer Name"). Without them
project 58 drew Nichelle Nichols as a different woman in each scene. None for a video that hides faces, and
revered religious figures are never in the cast. A scene inside a film or TV show (the planner's
`fiction`) gets no era tag, so a starship bridge isn't dressed in 1960s hats. Nor does a scene the planner marks as set today (`present_day`: historians now, a memorial visited today), whose shot then starts with "Modern-day"; project 58's and 59's historians came out in 1960s and 1940s suits. A shot of named people (not a crowd) keeps the era and "Nothing modern" but not the era's clothes list (`Scene#without_wear`): told what "anyone in view" wears, FLUX klein surrounded Jackie Robinson with men in fedoras and put one on him at bat. A team's uniform by name ("a Kansas City Monarchs uniform") becomes a plain sports uniform with no lettering (`Scene#plain_uniforms`), since the name came out as gibberish on the chest; an army's, a country's or a film's keeps its name. A shot of writing (papers, paystubs, bank and
bill statements, receipts, spreadsheets, app screens, charts, logos and brand names, `Scene::TEXT_SUBJECT`)
shows the people and place of the moment instead, and in a drawn look a person acting it out
(`Scene::PERSON_MOMENT`): project 51's whiteboard pictures of paystubs and bank apps came out with
gibberish. The AI tab's box starts from this same prompt (`Scene#suggested_ai_prompt`), not the planner's
raw idea, so "Make again" keeps the rules. The whiteboard look asks for large marker drawings on a plain
white background (half of project 51's pictures were photos of a board on a wall), and the picture
check is told a drawn look, so a plain sketch isn't failed for lacking realism: told what "anyone in view" wears, FLUX klein put
people round a microphone, a church and a villa (project 48). Until 2026-12-03 a long period description (the place, season, light and
people in suits) and a "setting first" line went into every prompt, and all 16 pictures of project 47
became the same crowd on a castle lawn. Every AI
picture is then checked (`Ai::AiPictureCheck`, a small preview shown to gpt-4o-mini at high detail, about
$0.0014) for hard problems only: in a story with a period, a later era or the wrong side (with none, the story
is set today and modern is right); writing; wounds; malformed people or no clear subject. A loose or simple
fit is never a reason (it threw away project 46's opening clip for not showing an X-ray). These fail it, and it is made once more told
what to avoid; one that fails twice is kept and badged **Check this AI picture** (`ai_flagged`) with the
reason. Project 42 got a modern assault rifle, American helmets and a book of gibberish unchecked. Safety
rules are always added (made-up people may show
their faces but must not look like anyone real; a scene about a real person may show them, faces
included; no text or logos). Only Islamic topics hide faces: the Sahaba and the awliya never with a face
(`no_face`), the Prophet ﷺ and the other prophets never shown at all (`no_figure`). Each video has an **AI image look** (one of the looks under "Single
tools", or its own style; `Project#look_options`), picked on the new-video form
(`settings["ai_look"]`); a scene's AI generate tab can pick a different look for that scene only.
Scenes about a real person use the video's look like any other (before 2026-11-26 they were
painted and kept every face turned away). Revered religious figures always follow their depiction
rule. AI images are stored in Active Storage, labelled **AI**, and the project's
`settings["ai_images"]` is set so the description can say so.

**Credits.** `users.credits_balance` is the balance; `credit_transactions` records every change
(grants positive, charges negative, with the balance after). Charges lock the user row, so two
requests can't spend the same credits. Grant credits with
`bin/rails "credits:grant[test@example.com,20]"`. There is no purchase flow yet.
The **Credits** page (`/credits`, from the sidebar or the balance in the top bar) shows the
balance and roughly what it makes (AI images, seconds of Balanced video at 720p, characters of
voice-over; `CreditsHelper#credit_buys`), what was spent, refunded and added in the last 30 days,
how charges and refunds work, every price grouped by where it's spent (New project, each studio,
with a rate per quality for video engines; `CreditsHelper#credit_price_groups`, read from
`CreditPricing`, `Project.hook_format` and `config/creation_models.yml`, so it follows price
changes), what is free during early access, and the latest 50 ledger entries in words
(`CreditsHelper::REASONS`). Below 50 credits (`CreditsHelper::LOW_BALANCE`) the balance there and
in the sidebar turns red. The public **Pricing** page (`/pricing`, a tab in the landing page's
top menu) explains credits to visitors with the same prices as a flat list
(`CreditsHelper#credit_prices`, including the opening clip and AI thumbnail) and says plans and
credit packs are coming soon.

Commons uses `api.wikimedia.org` (search), `en.wikipedia.org` (metadata and license) and
`upload.wikimedia.org` (files). These work from networks that block `commons.wikimedia.org`.
Requests back off on HTTP 429 using `Retry-After` (at most 3 attempts).

The planner runs only when the script or the narration length changes. Repeated clicks reuse the
stored plans, so they don't pay again. Each planner call is recorded in `ApiUsage` as `scene_plan`.
Tests use fakes and clear `OPENAI_API_KEY`, so they never make a paid call.

### Music (Render step)

The music card at the top of the Render page (`music/_library`; `/music` redirects there) is kept
compact (one row for the chosen track and its volume, a short scrollable list below) and lists
suggested Wikimedia Commons tracks (`Media::CommonsAudioSearch`, no key) for the project's tone;
there is no search box. It keeps public domain, CC0, CC BY and CC BY-SA tracks between 1 and 15
minutes and under 40 MB. **Use** stores the choice and `PrepareMusicTrackJob`
downloads it from `upload.wikimedia.org` (the only host accepted) and measures it with ffprobe.
Uploads accept MP3, M4A, WAV, OGG or FLAC up to 40 MB. Music opens once the voice is
confirmed. **Render video** waits for a track that is still being prepared, and refuses a track
that failed. Changing the volume slider saves it at once. The suggestions are cached for
an hour.

### Render (step 5)

Drawn looks and your own style are flat drawings, so their render has no vignette, no dark band
behind the captions and no title over the opening.

`RenderVideoJob` builds the MP4 with ffmpeg (`Media::Ffmpeg`), at no API cost:
1. **Fit.** Each scene's image is fitted to a still slightly larger than 16:9. Images close to 16:9
   (width/height 1.45–2.2) fill it, cropped from 35% down where faces usually are; portraits,
   squares and very wide images are shown whole over a blurred copy. The still is lightly sharpened.
2. **Motion.** Each still zooms 7%, alternating in and out, sampled at fractional pixel positions
   every frame (ffmpeg `perspective`, cubic) so it glides instead of shaking. Measured
   unevenness: 0.043 (was 0.478 with `zoompan`). **Video** scenes are cut from their source
   instead: downloaded once per render (up to 150 MB), filled to 16:9 with 5% trimmed from every
   edge (removes most timecodes, banners and corner logos on 4:3 archive footage), and the last
   frame is held if the clip is shorter than the scene. Each clip lasts an exact number of frames
   at 30 fps, so the clips add up to the narration's length.
   **Shots.** A scene longer than 5 s is cut into shots of 3–5 s (`Media::Ffmpeg.shot_frames`), so
   the picture changes every few seconds instead of holding for 10. A still takes turns between the
   wide zoom, a 1.35× close-up near the top-centre and an 18% left-to-right pan. The close-up and pan
   are skipped when they would enlarge the picture's own pixels more than 1.75× (soft), and the pan
   is skipped for pictures shown over a blurred copy (it would mostly move the blur). Footage cuts
   forward 2–8 s through its source between shots, or plays straight through when the source is too
   short for that.
3. **Captions.** When on (the default; a checkbox on the Render page), `Captions::AssBuilder` writes
   an ASS file from the word timings: 1–3 upper-case words at a time in the bundled Anton font,
   numbers and names in yellow, over a dark band, with the YouTube title (if written) as a hook
   over the first 2.8 seconds. This needs ffmpeg with libass; without it, the render finishes
   without captions and the page explains why.
4. **Sound.** The narration is cleaned first (`Media::Ffmpeg::VOICE_CHAIN`: 48 kHz, a 70 Hz
   high-pass, a gentle compressor and a limiter for its few sharp peaks). Music, if any, is first
   brought to −16 LUFS (measured over its first two minutes, `Media::Ffmpeg#loudness`; at most
   18 dB up or down), so its volume means the same for every track: at the default 18% the bed sits
   about 15 dB under the voice. Before this, the hand-picked tracks at 18% ranged from −24.5 to
   −39.4 LUFS; levelled they measure −31.5 to −32.8. It loops underneath, ducks while the voice
   speaks, and fades in and out. The final mix is
   normalised to −16 LUFS; YouTube turns louder audio down anyway. Text to speech downloads get the
   same voice chain (`master_voice`).
5. A light vignette is added, and a 1280x720 thumbnail is taken from the first second.

Remote images are downloaded at render time (`Media::Download`: HTTPS only, follows redirects,
backs off on 429, 30 MB limit). Progress is broadcast to the page ("Preparing scene 3 of 12...").
If rendering fails, the reason is shown and any earlier video is kept. Rendered files are stored
with Active Storage (`storage/` in development). The production Docker image installs Debian's
ffmpeg, which includes libass; the fonts ship in `fonts/` (Anton, SIL Open Font License).

### Publish (step 6)

**Write details** runs `GenerateMetadataJob`: one JSON call to the text model
(`Ai::MetadataGenerator`) for a title (max 100 characters), description, up to 15 tags (max 450
characters in total) and one YouTube category. `VideoDescription` then appends, from the
project's own data: "Narration is AI-generated.", "Some images are AI-generated." (when an AI
image is used), image credits for every Commons image, and the music credit. The details are
editable, **Copy all details** copies them as one block, and the MP4 and thumbnail download from
the page.

### Landing pages

Two public pages for signed-out visitors share one layout, menu and stylesheet. The menu (`landing/_nav`) is
**Home · Video · Image · Voice · Faceless YouTube · Pricing**, marking the page you're on; below 1000px it
keeps YouTube, Pricing, Sign in and Get started (Pricing drops below 560px).

**Home** (`LandingController#home`, `/` while signed out) shows everything Scenivora makes, for any feed
(TikTok, Reels, Shorts, YouTube, posts): a hero over a dimmed 19-second loop of what Scenivora makes
(`app/assets/videos/home-hero.mp4`, 2.4 MB: the four clips and the four animated looks cross-faded with
ffmpeg, no sound; it plays only on screen, not below 760px and not with reduced
motion), whose showcase switches between a Video studio clip, four
looks, a voice to play and a YouTube brief with its script's opening (radio tabs styled with `:has`, no
JavaScript), then Video studio (two clips, the engine count, clip lengths and top quality read from
`config/creation_models.yml`, then four shots of a Thermopylae film, `LandingHelper::FILM_SHOTS`), Image
studio (eight looks' samples, four of them animated from the picture in Video studio,
`LandingHelper::ANIMATED_LOOKS`), Text to speech (every voice with its
shipped sample to play, `voice-sample`), Faceless YouTube (the four steps and a link to the YouTube
page; no promise of earnings: YouTube pays only channels in its Partner Programme), the three shapes,
how it works, the house rules and a call to action. It uses only media already made and shows no prices.

**YouTube** (`LandingController#show`, `/youtube` while signed out; signed in, `/youtube` is the user's
channels) is the page that was the home page until 2026-12-01, unchanged, with its own layout
(`layouts/landing`) and stylesheet (`landing.css`, nested under `body.landing` because
`stylesheet_link_tag :app` loads it on every page). The hero is a 3D helix of storyboard frames
drawn with three.js (`landing_stage_controller.js`); three.js is vendored through importmap with
`preload: false` and imported only when that controller connects, so app pages never download it.
The sections: the hero (its last word cycles through the video types, `landing_rotate_controller.js`;
"video" stays for screen readers and with reduced motion), **Made with Scenivora** right under it
(four AI clips, two made for the page and two from Video studio, `LandingHelper::CLIPS`, re-encoded without sound into
`app/assets/videos` with a poster frame; they play muted and looping only while on screen,
`landing_reel_controller.js`), How it works (four steps: research and script,
storyboard, Finish my video, publish), **Real output** (tabs for five briefs from the 2026-11-24
type tests with the opening of each real script, unedited, and how long it took;
`LandingHelper::EXAMPLES`; plain radio tabs styled with `:has`. `landing_examples_controller.js`
plays each one live while the section is on screen: the brief types in, the chips pop in, the look
picture drifts, the opening types out with a cursor, then a bar on the tab fills and the next one
starts, until the visitor picks a tab. Behind it, a slowly drifting glow takes the colour of the
example on screen (amber, violet, orange, teal, deep blue) over a faint panning grid. Each line keeps its full text, with the untyped part
transparent, so screen readers and search engines always get all of it; nothing moves with reduced
motion), **Any style** (every
look's sample from `app/assets/images/looks`), the picture funnel, the render specs (the loudness is
read from `Media::Ffmpeg::LOUDNESS`, the filler cut-off from `Media::Fillers::MODERN_BEFORE`), the
narrators (`Ai::SpeechGenerator::VOICES`), **Studios** and the house rules. The page shows no prices
or costs until pricing is decided; the Pricing page has them.

### Admin dashboard (`/admin`, its own login)

Separate from the user app: admins are their own accounts (`Admin`, Devise, no sign-up or password
reset) and sign in at `/admin/sign_in`; `bin/rails "admin:create[email]"` makes one with a random
password. The dashboard has its own light layout (`layouts/admin`: a top bar with the tabs, the admin and
Sign out; no user sidebar or credits). A signed-in user is sent to the admin sign-in like anyone
else, and an admin isn't signed in to the user app. `Admin::BaseController` guards it; the tabs are:

- **Dashboard** (`Admin::DashboardController`): AI spend today, 7 and 30 days, and per day for 14
  days against the $1-a-day budget; what the spend went on (top 10 operations); users, new this week,
  and credits they hold; projects by status, Shorts and YouTube uploads; studio results; the job
  queue; the newest projects with their AI cost.
- **Analytics** (`Admin::AnalyticsController`): the last 30 days day by day (AI spend against the
  budget, credits used by users, projects made, studio results, sign-ups; each bar has a tooltip and
  the numbers are in a table for screen readers), how far projects get (made, script written,
  rendered, on YouTube), the average AI cost of a finished Short and long video, the video types
  picked, spend per provider and the users who cost the most.
- **Users**: everyone, with credits, projects, studio results and AI cost over 30 days (a cost counts
  for a user through its project or creation too, `ApiUsage.sum_by_user`). A user's page adds or
  removes credits (`User#adjust_credits_by_admin!`, shown in their history as added or removed by
  Scenivora, never below zero) and lists their projects and credit history.
- **Projects**: every user's projects, filtered by status, with AI cost and whether they went to YouTube.
- **Jobs**: Solid Queue's counts and failed jobs with their error and **Retry** (asks first, as a
  paid job may cost again). Shows "not available" where there's no queue database (tests).

Nothing in the dashboard deletes anything.

### Single tools (sidebar: Create)

**My media** (Create > My media, `/media`, `MediaController`) shows everything finished in the
studios in one place, a section per kind (Videos, Images, Voice-overs) with counts and a filter,
using each studio's result card, plus **Films** (joined films from "Direct multiple clips", each with
its player, Open film and Download). The studios still list their own results too.

Separate from YouTube projects: each tool makes one thing with a model the user picks, charged in
credits by that model. The tabs are **Video studio**, **Image studio** and **Text to speech**
(`/create/:kind`, `CreationsController`; there's no text tool). Each page has a form and the user's last
20 results with playback and download. All three studios follow one layout: describe it first, the
main choice (look, voice) as one row that shows it and opens its cards on **Change** (closing once
one is picked), the format, then the engine (one quiet line while there's only one engine, a row
with cards once there are more); a sticky monitor with the cost and Generate on the right; the
results ("Your clips", "Your images", "Your voice-overs") under the form. The shared row styles and
step headings are in `StudioHelper`.

- Models live in `config/creation_models.yml` (key, name, provider, model, price, credits). A tool
  with no models shows "Models coming soon" and a **Soon** badge in the sidebar. So far:
  - **Text to speech:** Kokoro-82M on DeepInfra, shown as "Standard voice · Kokoro 82M", 1 credit per started
    1,000 characters (placeholder). A studio like the others (`creations/_speech_studio`,
    `speech_studio_controller.js`): the script with a character count, the **Voice** row opening
    nine voice cards whose play buttons preview the sample (and pick the voice without closing the
    row), a speed slider, then the engine; the
    monitor's waveform moves while a sample plays, and it shows the voice, speed, characters,
    estimated length (about 150 words a minute) and cost. Results are cards with the player.
  - **Image studio:** six engines to pick from (since 2026-12-04), as cards with "best for" tags, speed and
    credits (`config/creation_models.yml`): GPT Image 2.6 Flare (OpenAI direct, `gpt-image-1-mini` until OpenAI
    shut it down on 2026-12-01; best at text, 10 credits), and through Runware Nano Banana 2.1 (Google, 12),
    FLUX 3.1 Image (5), Seedream 5.5 (ByteDance, 7), Ideogram 4.6 (20) and FLUX 3 Klein (1). Each was tested with
    one thumbnail; all six spelled the title right. Runware's terms allow commercial use of these partner
    models' images. A Runware model sends its own sizes per shape (Nano Banana takes only fixed sizes, 1376×768
    for 16:9), and only the old FLUX.2 klein 4B has its border trimmed. One of the looks (below), size landscape, portrait, square or **YouTube thumbnail**
    (1536×864, 16:9): the one shape that may carry words, a short title the user puts in quotes, drawn big and
    bold (`Ai::ImageGenerator::THUMBNAIL_RULES`). A description up to 1,000 characters. The page is a studio like
    Video studio's (`creations/_image_studio`, `image_studio_controller.js`): describe the picture,
    the **Look** row, the shape, then the engine on the left; a monitor that previews the shape and look, reads the
    settings back and shows the cost on the right. `Ai::ImageGenerator`'s safety rules apply: made-up people
    only (faces allowed), no text or logos.
    Results show as a gallery (3 columns on desktop, 1 on a phone) in each image's own shape. A
    click opens a viewer with the whole prompt, details, download and "Use this prompt again"; a
    failed image has "Try again". Both open the form filled in from that result (`?from=<id>`).
    The viewer's **Animate** opens Video studio with that image as the starting picture.
    A result that failed has **Remove** (in all three studios); finished ones can't be removed there.
    **Characters** (since 2026-12-04; sidebar **Create characters**, under Image studio; `CharactersController`,
    `Character`). **My characters** (`/create/characters`): search, a filter by look, a card per character
    (picture, description, look, "Used N×", **Use** to open Image studio with them picked, **Open**, and a
    menu with Rename and Remove), and **New character**. **New character** (`/create/characters/new`):
    **Describe** (name, description, **Suggest with AI**, look) then **Make 4 faces**: four draft portraits on
    FLUX 3 Klein, 1 credit each, all charged or none (`Character.make_drafts!`; one person, waist up, facing
    the camera, plain background). Pick one, then **Save character** (a copy of its picture; the draft keeps
    the description and look, and brings the ready drafts of the same face as **angles**, up to four) or
    **More like this one** (the picked face drawn from four angles: 3/4 left, 3/4 right, side, smiling; 2
    credits each since Klein costs more with a reference picture; `options["like"]` points at the face's
    first draft). The card shows the front with a 3/4 and a side view; Image studio sends the front and
    every angle as reference pictures. Drafts belong to a `session` and show only there, not in Image
    studio or My media. Or **Upload a photo** (JPEG, PNG or WebP, under 10 MB, free), or **Save as
    character** in Image studio's viewer. **Suggest with AI** (`Ai::CharacterDescriber`, one gpt-4o-mini call,
    free to the user) writes the description from the name and any notes, never for the Prophet ﷺ or his
    Companions. **Open** shows the character large with Rename, Remove and the images made with them. Up to
    24 a user; removing one keeps its images. Once the user has a character, Image studio shows a
    **Character** step; the picked one's picture goes along as a reference picture (Runware
    `inputs.referenceImages`) and the prompt starts "<name> is the person in the reference picture: keep
    the same face, hair, build and clothes" (`Ai::ImageGenerator::CHARACTER_LEAD`). Only engines with
    `references: true` can take one, for now **FLUX 3.1** (tested); picking a character switches the
    others off. Video and storyboards don't use characters yet. **Starter cast** (bottom of My characters;
    `config/starter_characters.yml`, `StarterCharacter`, pictures in `app/assets/images/starter_characters/`):
    six ready-made characters (Coach Maya, Dr. Hassan, The Storyteller, Captain Reyes, Sam, Stick), each a
    front and four angles made once on Klein; **Add for free** copies one into the user's characters
    (`Character.from_starter`, which keeps its description, look and `starter_key`).
  - **Video studio:** eight engines on Runware, each with its own lengths, sizes and settings in
    `config/creation_models.yml` (`Ai::VideoGenerator` reads them): **Cinematic** (FLUX 3 Video,
    720p/1080p, 5–20 s, sound switch), **Balanced** (Wan 3.0, 480p/720p/1080p, 5–30 s, sound
    switch), **Fast** (LTX-2.3 Fast, 576p, 5–20 s, sizes in multiples of 64) and **Draft** (MiniMax
    H3 Lite, 480p/768p, 5–15 s; with a starting picture it takes the picture's shape), plus four
    that charge more for sound (`credits_per_second_with_sound`, switched in `providerSettings` by
    `sound_setting`): **Lifelike** (Veo 3.1 Fast) and **Premium** (Veo 3.1), 720p/1080p, 4, 6 or 8 s,
    16:9 or 9:16 only, which always rewrite the prompt themselves (Google's enhancePrompt can't be
    turned off, so our safety text may be reworded); **Action** (Kling 3.0 Pro, 1080p, 5–15 s) and
    **Motion** (Kling 2.6 Pro, 1080p, 5 or 10 s), which with a starting picture take no size at all
    (`picture_drops_size`). The studio and the estimate charge the with-sound rate when sound is on.
    The four new engines are not yet tested with a real call. A shot
    description (up to 1,000 characters), an optional starting picture (upload, or **Animate** on
    an image result), one of the five looks, shape, length, quality and sound where the engine has
    a switch. The page has three tabs (`studio_tabs_controller.js`; `#films` and `#agent` open the
    second and third): **Single clip**, **Film** and **Film Agent**. The Single clip form follows the order people think: **01 Describe the shot**
    (with AI Enhance, and "Start from a picture" under it), **02 Look** and **04 Engine**, each one row
    showing the choice (the look's sample; the engine and its price) that opens its cards and closes
    once one is picked, and **03 Format** (shape and quality, then length on its own row, as Balanced
    offers five). A new clip starts on Balanced (Wan 3.0, `CreationsController::DEFAULT_MODELS`; FLUX
    costs 70% more). **Your clips** follow the form. The eight engine cards each show the model's own
    name (`product` in the config), what it's good for, its limits, and its price for the length and
    quality picked now (or the nearest it offers); the studio hides choices the chosen engine
    can't do, the monitor shows "5 s × 20 credits/s at 720p", and each result names its model.
    Charged per second by engine and quality: 1 credit = $0.01 and a second costs 2x the list
    price, rounded up (placeholders until pricing is decided): Cinematic 34/58, Balanced 10/20/40,
    Fast 6, Draft 5/8 credits per second. The page is a "studio"
    (`creations/_video_studio`, styles in `studio.css`): a console (the shot, start frame, look,
    format) and a sticky monitor that reshapes its preview frame to the chosen shape, shows the
    start picture or the look's sample, reads the settings back, and shows the cost, disabling
    Generate when the balance can't cover it (`video_studio_controller.js`). **AI Enhance**
    (`Ai::PromptEnhancer`, one gpt-4o-mini call, about $0.0002, free to the user and recorded in
    `ApiUsage` against the user) rewrites a short idea as a detailed shot, with Undo; 10 a minute. Runware takes 1–2 minutes, so the task is sent async and polled every
    8 s (15 minutes at most). The page reminds the user that realistic AI footage needs YouTube's
    "altered or synthetic content" set to Yes.
    The **Film** tab ("Your films", `creations/_films`, three steps spelled out; untouched empty films
    aren't listed) is for several clips joined into one: **New film** opens a
    film page (`/create/video/films/:id`, `FilmsController`, `films/show`; an untouched empty film is
    reused rather than making another, `Film.open_for`). Its layout, top to bottom:
    - **My films** (a list to switch film) and **+ New film**; the **shape** (Landscape, Portrait or
      Square, the same for every shot, under "Film · Portrait 9:16 ▾") and the **title**, both saved
      as soon as they change; the shot count and length.
    - **The filmstrip** (up to 20 shots, `Film`, `FilmShot`): each shot's chosen take (or start
      picture) with its number, a TEST / FINAL / MAKING badge and its name (`FilmShot#label`: its
      title, else the scene's first words). Click one to open it below (`?shot=id`); drag to reorder
      (`filmstrip_controller.js`, `FilmShotsController#reorder`, `Film#reorder!`); **+ Shot** adds one.
    - **The open shot's editor** (`films/_shot`, `film_shot_controller.js`), with its **takes** on the
      right; its settings are chips that open small panels (`popover_controller.js`, one at a time).
    - **The film bar**: how many shots have a take, finals and tests, what a final of every shot
      costs; **Preview film** (`film_preview_controller.js`: the chosen takes played in order in the
      browser, nothing joined or charged), **Finals for all** (`FilmsController#finals`,
      `Film#finals_plan`: a final take of every shot that can have one now, charged together after a
      confirmation naming the shots and the total; a shot that carries on from one without a final
      take waits), **Join film**, the joined film to watch and download, and the AI footage note.

    The editor has:
    - the shot's **name** (saves itself) and where it starts, and a **⋯** menu: Move earlier, Move
      later, Remove (a removed shot's takes stay in My media);
    - its own **engine** (Wan 3.0 for a new film), **look**, **quality**, **length** and **sound**
      (`FilmShot#options`), each saved as soon as it changes. A new shot copies the shot before, so
      the cuts match unless the user changes one; a new engine moves the length and quality to the
      nearest it offers;
    - a **Character** chip (`FilmShot#character`, since 2026-12-05): who is in the shot, picked from
      the user's characters (or + New character); a new shot copies it from the shot before, so a film
      keeps the same person. With a character, **Generate** draws the start frame on FLUX 3.1 with
      all the character's pictures as references (the same AI image price), and the clip starts from
      it;
    - a **start frame** (optional, with **Clear**): **Generate** (an AI picture of the description
      in the shot's look and the film's shape, `GenerateShotKeyframeJob` with `IMAGE_PROVIDER`, or
      FLUX 3.1 with the shot's character, the AI image price in credits), **Upload**, **My media** (a picker of the user's Image studio
      pictures, `media_picker_controller.js`; the shot uses that file, nothing is copied), or **End
      of shot N** (on by default after the first shot: the last frame of that shot's take, cut with
      ffmpeg for free, so the action carries on across the cut);
    - a **Narration** box (optional: what the voice says over the shot, up to 600 characters) above
      the **Scene** box (what the camera shows, `prompt`). The narration shows about how long it takes
      to say (at `Project::WORDS_PER_MINUTE`) and warns when it runs past the clip: pick a longer
      length, or split it across two shots. The voice itself isn't made yet. Camera moves and light
      go in the scene's own words (AI Enhance adds them). The name, narration and scene save
      themselves as they're typed (`film_autosave_controller.js`, a JSON
      PATCH), and any button on the page waits for that save first, so a take is never made from
      older text; the start-picture and take buttons unlock as soon as there's a description.
      **AI Enhance** (the same `Ai::PromptEnhancer` as Video studio, with Undo) writes the scene from
      the narration when the scene is empty, or improves the user's own, keeping on from the shot
      before (the Prophet ﷺ and the Companions never shown);
    - a **Result** column beside the description: its **takes** T1, T2... with a small player (★ is the one in the film: the starred take, else the newest final
      take, else a test clip), **+** for another of the last kind, and two buttons: **Test clip**
      (MiniMax H3 Lite at 480p, a cheap preview to check the motion; `draft` in the code) and
      **Final take** (the shot's engine at its quality). Takes are Video studio clips
      (`FilmShotsController#take`, `Creation` with `film_shot_id`, draft ones `options["draft"]`),
      charged and refunded the same way; a cut last frame is deleted again if its take can't start.
      **Join the film** is free (it warns, and asks first, when a shot only has a test clip):
    `JoinFilmJob` brings each chosen take to the film's size (its shape at the best quality among the
    chosen takes), 24 fps and a stereo track (silent
    for a take without sound) and joins them into one MP4 to watch and download. Changing a take
    or the settings doesn't touch takes already made; join again to update the film. Takes are
    listed on the film page, not in Video studio's "Your clips".

    The **Film Agent** tab (`creations/_film_agent`, `film_agent_controller.js`, since 2026-12-17)
    plans a whole film from an idea. The user writes the idea and picks the **length** (30 s, 1, 2 or
    5 minutes; 1 minute to start, `Film::AGENT_LENGTHS`), the **engine**, look, shape, quality, clip
    sound, **test clips first** and up to four of their **characters**. The **estimate**
    (`Film.agent_estimate`: final clips, test clips, one start picture per 30 s assumed and the
    voice) updates as they change, and **Start planning** is off when the balance doesn't cover it.
    Start (`FilmAgentsController#create`, `Film.direct!`) charges nothing: it saves a film with
    `brief` and `agent` (length, choices, `step`) and no shots, and `DirectFilmJob` asks
    `Ai::FilmPlanner` (one gpt-6.1-terra call) for a title and the shots: narration, scene, length,
    character and whether each carries on from the shot before (start: End of shot N) or opens
    somewhere new (start: its own picture). A shot where a character appears for the first time
    always gets its own picture, drawn with their pictures: it's the only way their face gets into the
    film. In code each shot is made at least as long as its line
    takes to say and snapped to the engine's lengths, unknown characters are dropped and texts are
    capped. Every shot gets the film's engine, look, quality and sound. While it plans, the film
    page shows **Planning your film** (`films/directing`), or why the plan failed; then it opens as
    an ordinary film (with a Film Agent note and the idea) whose takes are made with Test clip,
    Final take or Finals for all, then joined. Planned films are listed on the tab, not under Film;
    they may have up to 60 shots (`Film#max_shots`). Not built yet: the agent making the start
    pictures, takes, voice and music itself.
- **Looks** (`Ai::ImageGenerator::LOOKS`): Documentary photo, Cinematic film still, Vintage archive
  photo, Oil painting, Ink & watercolour, and the drawn looks (Stickman, Whiteboard sketch, 2D
  cartoon, Anime style, Comic book, 3D animated, Clay animation, Pixel art), which ask for one
  simple style throughout and no writing: the prompt starts "Wordless …", and notes, screens,
  calendars, charts and speech bubbles are left blank or show icons (the first full Stickman video
  drew gibberish words on them). A drawn look's AI prompt also leaves out the narration, and every
  prompt leaves out quoted text. The scene planner is told to avoid visuals that need writing, but
  still asked for them in 4 of 17 scenes, so a drawn look's prompt also drops such phrases in code
  (`Scene#without_writing`: "with the formula written on it" goes, "handwritten" becomes "blank", a
  diagram becomes "a simple drawing"). In a drawn look, a picture idea it can't draw (writing, a graphic, a scan or X-ray, a "visual summary":
  `Scene::DRAWN_CANNOT_SHOW`) becomes one person acting the moment out (`Scene::PERSON_MOMENT`) plus the
  narration, since project 46's stickman got empty standing figures for "an MRI scan". In any other look, a picture idea that is itself writing or an edited graphic (a timeline, graphic,
  montage, comparison, question mark, title card, caption, map or "visual representation"; or a newspaper
  or headline, a telegram, petition, letter, document or poster: `Scene::TEXT_SUBJECT`) becomes "the
  people and place of this moment, with no writing in view" plus the narration, as a newspaper
  headline came out as a fake front page of garbled text. Books, diaries, notes and pages count as
  writing too. A picture idea with violence, wounds or the dead (`Scene::VIOLENT_SUBJECT`) becomes "a
  calm, wide view of the place and season of this moment" plus the narration, and a real person's AI
  image is their moment, not a posed portrait, face visible (`Scene::NOT_A_PORTRAIT`): project 42 got "a soldier being hit
  in the face" and an AI "Simo Häyhä" who looked nothing like him. Image studio and Video
  studio share them; each adds its own style text to the prompt (`STYLE_RULES`, and the video
  versions in `Ai::VideoGenerator`). "Your own style" is for projects only.
- A `Creation` row holds the tool, model, prompt, options (voice, speed; style, size; style, shape,
  duration, resolution, sound), status, the file and, for a video, its `input_image`.
  `Creation.start!` charges the credits and queues `GenerateCreationJob`, which refunds them if it
  fails. Speech: up to 10,000 characters, voiced like a video's narration (`Narration`)
  and mastered to one MP3. Image: one `Ai::ImageGenerator` call, saved as a PNG. Video: one
  `Ai::VideoGenerator` call, saved as an MP4. The real cost goes to `ApiUsage` against the creation
  (`create_speech`, `create_image`, `create_video`).

### Captions (SRT)

Voice generation makes one speech request per paragraph (`NarrationParts`; a paragraph over
1,000 characters is split at sentences) and measures each part with ffprobe. The track stores
each part's text, start and end (`audio_tracks.timings`), scaled to the joined file's length.
TTS is billed per character, so this costs the same as before.

Kokoro returns each spoken word's start and end. When a part's words pair up one to one with the
script's, the part keeps them (`"words"`, under the script's own spelling) and the captions use
them as they are. The estimates below are the fallback.

The joined narration's pauses are measured too (`Media::Ffmpeg#silences`, ffmpeg `silencedetect` at
-35 dB, 150 ms or longer, free) and kept with each part (`"pauses"`); a voice made before this gets
them at its next render. `Captions::WordTimings` spreads each part's words over its speech only, not
the silence at its start and end, weighted by word length (a digit counts as 4 letters: "711" is
"seven hundred eleven"), and matches each pause to the clause break (a word ending in , . ; : ! ?) it
falls after, so a caption changes when the voice does. Before, project 56's captions ran a median
0.34 s and up to 2.7 s behind the voice; with its pauses, every clause break is within 0.3 s (90%
within 0.24 s). `Captions::Srt` groups words into one-line cues of up
to 42 characters, ending at sentence or clause breaks (a sentence's last word may run 8 characters
over rather than sit alone). Voice tracks made before part timings fall back to spreading the whole
script across the narration; the Publish page says when timing is approximate, and regenerating
the voice makes it accurate.

The same word timings drive the burned-in captions (see Render).

### Voice generation

`VoicesController#create` stores the chosen voice and speed on the project's `AudioTrack`, makes that
voice the project's narrator (`voice_name`, so Finish my video keeps it instead of making it again in the
storyboard pop-up's voice) and enqueues `GenerateVoiceJob`. The job:

1. Builds the narration with `Narration`, as the voice guide says (`docs/VOICE.md`):
   - one request per paragraph, as WAV with word timestamps, through `Ai::SpeechGenerator`
     ("Generating part N of M...");
   - the project's pronunciations (`settings["pronounce"]`, set in the Voice pop-up) replace
     whole words in the text sent, never in the script or captions;
   - silence around each part: 0.15 s before the first, 0.45 s after a paragraph, 0.6 s after a
     question or a line of 8 words or fewer, 0.8 s at the end, counted in the part's timing;
   - the WAV parts joined, brought to -25 LUFS and encoded to MP3 once, at 192 kbps.
2. Measures the narration's pauses, for parts without the voice's word timings.
3. Stores the parts' timings; the track's digest covers the script and the pronunciations, so a
   change to either makes the next render voice it again (`Project#narration_outdated?`).
4. Attaches the MP3 (replacing any earlier file), sets the track `ready`, the project
   `voice_ready`, and `settings["ai_voice"]`, and records an `ApiUsage` row.

On any error the track is marked `failed` with a readable message. A missing ffmpeg produces
"ffmpeg is not installed. Install it with `brew install ffmpeg`...".

Voice samples are shipped as files in `public/voice_samples/`, so previews make no API calls.
They were generated once with `bin/rails voice_samples:generate`, which skips voices that already
have a file. Run it again after adding a voice. Previews play at the chosen speed in the browser,
so moving the slider costs nothing. The final narration sends the voice and `speed` to DeepInfra.

### Cost cap

Each project may spend $0.50 on AI providers (`Project::COST_CAP_USD`, from `PROJECT_COST_CAP_USD`).
`Project#reserve_budget!` runs before an AI image, the opening clip or the AI thumbnail is queued
(spent plus the estimates of queued work, `STEP_ESTIMATES_USD`), and `Project#check_budget!` before
each paid step runs (research, picture catalog, script, storyboard, picture search, and each queued
job). Either raises `Project::OverBudget`, an `Ai::Error`, so the step fails the usual way, refunds
its credits and shows "… skipped: this video has spent $0.49 of its $0.50 limit." The voice and
YouTube details are never skipped. See `docs/COSTS.md`.

### Provider boundary

Callers never talk to OpenAI directly. Everything goes through the service objects, so a provider
can be swapped in one place:

- `Ai::TextGenerator` (scripts, planner, YouTube details), `Ai::SpeechGenerator` (narration and samples),
  `Ai::ImageGenerator` (AI scene images)
- `Ai::OpenaiClient` builds the shared OpenAI client
- `Ai::Error` is the one error class callers rescue
- `Media::Ffmpeg` wraps ffmpeg and ffprobe; `Media::Download`, `Media::CommonsSearch` and
  `Media::CommonsAudioSearch` handle Wikimedia

### Routes

| Method            | Path                           | What it does                              |
| ----------------- | ------------------------------ | ----------------------------------------- |
| GET               | `/`                            | Home page (signed out), projects list (signed in) |
| GET               | `/youtube`                     | YouTube page (signed out), YouTube channels (signed in) |
| GET, DELETE       | `/youtube/:id`                 | A connected channel's insights (`?days=7/28/90/365`); disconnect |
| POST, GET         | `/youtube/connect`, `/youtube/callback` | Google sign-in to connect a channel   |
| GET, POST         | `/projects`, `/projects/new`   | List and create projects (`generate=1` also starts the script) |
| GET               | `/projects/:id`                | Project page: script, wizard, narration voice |
| POST, PATCH       | `/projects/:id/script`         | Generate or rewrite; autosave             |
| GET               | `/projects/:id/voice`          | Voice tab: generated voice and narration voice box |
| GET               | `/projects/:id/scenes`         | Scenes: timed scenes and their free images |
| POST              | `/projects/:id/scenes`         | Create scenes and find free images (background job) |
| POST              | `/projects/:id/voice`          | Generate, regenerate (an identical ready voice only with `again=1`, after a confirm), retry |
| POST              | `/projects/:id/voice/confirm`  | Confirm the generated voice               |
| POST              | `/projects/:id/scenes/approve` | Approve scenes (every scene needs an image) |
| POST              | `/scenes/:id/images`, `/scenes/:id/search`, `/scenes/:id/ai_image` | Upload, search Commons, generate an AI image |
| GET, POST, PATCH, DELETE | `/projects/:id/music`   | Redirect to render; choose, volume, remove |
| POST              | `/projects/:id/music/upload` | Upload a track                       |
| GET, POST         | `/projects/:id/render`         | Render page; start a render               |
| GET, PATCH        | `/projects/:id/publish`        | Publish page; save YouTube details        |
| POST              | `/projects/:id/publish/generate` | Write YouTube details with AI           |
| GET               | `/projects/:id/publish/captions` | Download SRT captions                   |
| POST              | `/voice_samples?voice_name=…`  | Generate (once) and play a voice sample   |
| GET, POST         | `/create/:kind`                | Single tool (video, image, speech, text): form and results; generate |
| `/users/*`        | Devise                         | Sign up, sign in, sign out, password reset |

### Authentication

[Devise](https://github.com/heartcombo/devise) handles sign-up, sign-in (with "keep me signed in"),
sign-out and password reset. Sign-in and sign-up are rate limited in `app/controllers/users/`.
Reset links expire after 15 minutes. Every project page checks ownership, so one user cannot
open another user's projects.

## Pricing and limits

See [docs/COSTS.md](docs/COSTS.md) for what each script and voice costs, the free items, and the
expense log. In short: a 5-minute script costs well under a cent, and its voice-over about 7 cents.

- **Text:** `Ai::TextGenerator::PRICING_PER_MILLION` holds per-token prices for `gpt-4o-mini`.
- **Speech:** `Ai::SpeechGenerator` records the cost DeepInfra reports for each call, or $0.99 per
  million characters (the list price) when a reply leaves it out.
- Update these constants when you change models or when prices change. The app uses them only
  for the estimates it records.

## Known gaps and unverified details

- **Speech input limit:** `Ai::SpeechGenerator::MAX_INPUT_CHARACTERS` is 4,096; DeepInfra's schema
  allows 10,000.
- **Voice list:** `Ai::SpeechGenerator::VOICES` holds all 28 of Kokoro's English voices, best-graded first (`PRESETS`
  maps each to its Kokoro id). `REPLACED_VOICES` reads projects saved with an OpenAI voice.
- **Stuck jobs:** if the worker process dies during a voice run, the track stays `processing` and
  the page offers no reset. A timeout or cleanup task would fix this.
- **Sample usage:** voice samples are generated without a project, so their cost is not recorded
  in `ApiUsage`.
- **Browser check:** the UI has been checked through tests and HTTP requests, not in a browser on
  every screen size.
- **Credits:** only AI images charge credits, at a placeholder price. Credits are granted by hand
  (`bin/rails credits:grant`); there is no purchase flow.
- **Stuck renders:** if the worker dies mid-render, the project stays `rendering`. A timeout or
  cleanup task would fix this (same as stuck voice jobs).
- **Still images only:** scenes don't use video clips yet.
- **Worker restarts:** after a migration, restart `bin/dev`. A worker that started before the
  migration doesn't see the new columns and its jobs fail.
- **Production:** one server with Docker Compose, deployed with `bin/deploy`. Status, steps and
  commands are in [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md). Storage uses the server's disk.

## Troubleshooting

| Symptom                                                        | Cause and fix                                                                                   |
| -------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| Script or voice shows "OPENAI_API_KEY is not set"              | `.env` is missing the key, or the value is empty. Set it in `.env`, then restart `bin/dev`.    |
| Script shows "status 429" (quota or rate limit)              | OpenAI has no usable API credit. A card on file is not a credit balance: add prepaid credits under **Settings → Billing**. Nothing is charged for a rejected call. |
| Script or voice shows "Speech/Text generation failed: ..."     | Read the message after the colon. Quota errors mean billing or credits need attention.          |
| Voice shows "ffmpeg is not installed"                          | Run `brew install ffmpeg-full`, then restart `bin/dev`.                                         |
| Render page says captions would be skipped                     | The ffmpeg in use has no libass. Install `ffmpeg-full` (see Requirements).                      |
| `ffmpeg` in the terminal fails with "Library not loaded: libx265" | Homebrew upgraded a shared library. Run `brew upgrade ffmpeg`. The app keeps working via ffmpeg-full. |
| "Generating..." or "Starting..." never finishes                | The `jobs` process is not running. Start `bin/dev`, or run `bin/jobs` in another terminal.     |
| `Address already in use` on port 3000                          | Another process holds the port. Run `PORT=3100 bin/dev`.                                        |
| Sign-in page is unstyled                                       | Run `bin/rails tailwindcss:build` once, or keep `bin/dev` running for the CSS watcher.         |
| Password reset link not found                                  | Development does not send mail. Look in `log/development.log`.                                 |
| Sign-in attempts say "Too many sign-in attempts"               | Rate limit reached (10 per 3 minutes). Wait a few minutes.                                      |
| A job fails with "unknown attribute" right after a migration    | The worker started before the migration. Restart `bin/dev`.                                     |
| Render fails with "upload.wikimedia.org could not be used"      | The image host can't be reached from this network. Swap or upload that scene's image, then render again. |
