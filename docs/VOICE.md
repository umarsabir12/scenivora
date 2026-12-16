# Voice

How Scenivora makes narration, from the voice guide written for it (December 2026). Follow this
when changing voice code; measure before changing a number here.

## Provider

Kokoro-82M on DeepInfra (`Ai::SpeechGenerator`), Apache 2.0, $0.99 per 1M input characters
(tts-1 was $15). `POST https://api.deepinfra.com/v1/inference/hexgrad/Kokoro-82M` with
`text`, `preset_voice` (one voice: mixing sounds worse), `speed` (0.25–4), `output_format`
and `return_timestamps`. Field names confirmed from DeepInfra's schema
(`api.deepinfra.com/models/hexgrad/Kokoro-82M`), not only the demo form. The reply has `audio`
(base64), `words` (`text`, `start`, `end` in seconds) and `inference_status.cost` (USD).

## Rules

1. **One paragraph per request**, at most 1,000 characters (`MAX_INPUT_CHARACTERS`); longer
   paragraphs split at sentences.
2. **Voices.** The guide's five first: `am_michael` (history documentaries), `am_fenrir` (tension,
   war, mystery), `bm_george` (UK topics), `am_puck` (Shorts), `am_onyx`. Then every other English
   voice by Kokoro's grade. Keep one voice per channel. British voices are `bm_`/`bf_`.
3. **Speed** 0.8–1.4 (`AudioTrack::SPEED_RANGE`). New narration starts at 1.1 for long videos and
   1.3 for Shorts (`Project#default_voice_speed`); 1.0 suits a heavy or emotional story.
4. **Pauses** (`Narration`): 0.15 s before the first word, 0.45 s after a paragraph, 0.6 s after a
   question or a line of 8 words or fewer, 0.8 s at the end. Padded onto each part, so part
   timings, scene cuts and captions include them.
5. **Pronunciations** per project (`settings["pronounce"]`, the Voice pop-up): whole words only,
   in the text sent to Kokoro; the script and captions keep the real spelling.
6. **WAV parts, one encode.** Parts come as WAV, are padded and joined as WAV, and encoded to MP3
   once at 192 kbps. Joining MP3s left encoder padding at every join.
7. **Loudness.** Kokoro measured -25.3 to -20.9 LUFS on DeepInfra (2026-12-17; Fenrir loudest),
   not the -22 the guide expected. Each narration is brought to -25 LUFS, the level
   `Media::Ffmpeg::VOICE_CHAIN` was tuned on, so the chain's 6 dB makeup stays. The final
   `loudnorm` at -16 LUFS and the music level are unchanged.
8. **Captions** use Kokoro's word timings when a part's words pair up one to one with the
   script's; otherwise the measured-pause estimate (`Captions::WordTimings`).
9. **Scripts written to be heard** (`ScriptWriter::SYSTEM_PROMPT`): one idea per sentence,
   numbers and years in words, a question now and then, no symbols or abbreviations.

## Still to measure

- Kokoro's reading rate at 1.1x: `Project::WORDS_PER_MINUTE` (155) was measured on tts-1 at 1x.
- How often Kokoro's `words` pair up with the script's (hyphens, numbers, pronunciations).
- The guide's listening test: old and new narration at the same loudness, back to back; names,
  numbers, pauses, clicks at joins, captions on the right words.
