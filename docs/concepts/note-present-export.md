---
title: Present and export a note
description: A note fills the screen one chunk at a time, spoken in the user's voice, and saves as text, audio, or a captioned video.
package: core, app-ui, desktop, web, keyboard
---

# Present and export a note

A note holds prepared long-form text (`space-notes.md`). It leaves the editor
two ways, on both apps:

- **Present** — the note fills the whole screen, one chunk at a time, spoken in
  the user's voice. Live communication, not a file.
- **Export** — the note saves as **Text** (`.md`), **Audio** (`.mp3`), or
  **Video** (a 9:16 `.mp4` with word-synced captions).

One name for each thing: Present, Export, Text, Audio, Video. The tones are
Indigo, Ink, Paper, Cream, Sage, Blush, and Sky.

## The stage

Present is an overlay, not a route, so the address of the app stays on the note
the user is holding and the frozen route sets do not move.

`presentChunks` in `packages/core/rules/present/chunks.ts` cuts the note:

1. A line of only dashes or stars ends a section, as it did in the old slides.
2. A heading and each row of a list stand alone; a paragraph splits into
   sentences.
3. A sentence longer than 140 characters splits where the writer paused, and
   between words when there is no pause in it.

A chunk is **display** when it is a heading or the first words of a section,
and **support** otherwise. The markup never reaches the stage, the same way it
never reaches the voice.

`chunkFontRatio` gives the font size as a share of the stage width, from the
length of the chunk and the shape of the stage. The longest word fits on one
line, because a word does not break. The size then comes down until the lines
that the words wrap into fit the height of the stage. The live stage is full-bleed:
a Mac or an iPad faces the room in landscape, and locking a phone shape would
waste most of the screen. The 9:16 frame is the shape of the exported video
only.

## Two modes

- **Spoken** — each chunk is spoken through `speak()`, and the next chunk rises
  when the sound stops. This rests on one service contract: *`speak()` resolves
  when playback ends, not when it starts.*
- **Silent** — no audio at all. The presenter advances, and the partner reads.
  This works with nothing configured, which is why Present needs no setup.

A speaker switch in the chrome changes mode mid-story. Thirds of the stage move
back, hold, and on; the keys are `←` `→` `Space` `Home` `End` `Esc`.

The stage is a modal dialog. It takes the focus when it opens. Tab and
Shift-Tab go around the keys of the stage and never reach the note behind it.
When the stage closes, the focus goes back to the key that opened it.

## Tones

Seven tones in one picker, in two families:

| Family | Tones | Display face |
| --- | --- | --- |
| Keycap | Indigo (default), Ink, Paper | Noto Sans 700 |
| Reading | Cream, Sage, Blush, Sky | Fraunces 550 |

The serif is fetched only when a paper tint is chosen. Keycap tones sign the
corner with the September mark, paper tints with the wordmark. The same tone
skins the stage and the exported video. The choice is remembered in the
`present` setting, with the spoken or silent mode.

## Presenting into a call (desktop)

September Microphone captures native speech playback, so a callee hears a
presented note when the user enables the microphone in Talk.

## Present from the panel (desktop)

On desktop, Notes is in the floating panel. Present opens `PresentOverlay` over
the panel, as in the web app. The overlay calls `fullScreen(true)` when it
opens, and the panel fills the screen. The overlay calls `fullScreen(false)`
when it closes, and the panel goes back to its size.

In the panel, the note actions sit in a row above the note. See
[the floating panel](desktop-floating-panel.md).

## Present from the Write paper (macOS keyboard)

The macOS keyboard presents a Write document as slides, in the manner of iA
Presenter. It does not use `presentChunks`.

- `PresentDeckParser` cuts the note into slides at each rule (`---`). With no
  rule, each `#` and `##` heading starts a slide. With neither, the note is
  one slide.
- Headings, lists, quotes, tables, and code are the visual blocks of a
  slide. A slide takes one of five layouts: hero, title and blocks, split
  (text beside code or a table), quote, and statement (a slide with only a
  beat).
- A flush-left paragraph is a beat: the voiceover, which the audience does
  not see. A `//` line is a note to the presenter, and Present skips it.
- A beat keeps its [audio tags](audio-tags.md) for Eleven v3.

`PresentDeck` holds the slide, the beat, the pace, and the subtitles.
`PresentVoiceover` speaks a beat segment by segment, and waits at each
pause tag. `PresentAudioCache` keeps the ElevenLabs audio and its word times
on disk, under the SHA-256 of the text, the voice, the model, and the voice
settings. A beat fetches its audio only when it plays, and Present fetches
no beat ahead. Only Prepare Audio fetches every beat. If ElevenLabs fails,
the system voice speaks the beat, and Present goes on.

Present never makes narration on its own. It opens paused on the first
beat. The pace is Step by default: Play speaks the beats of one slide, and
then the deck stops and shows Play again. Next and Previous stop the speech
and stay paused, so a move never makes narration. Auto plays on across
slides, and a move while Auto plays goes on playing from there.

There is one window: `PresentStageController` opens a borderless window
above the keyboard, with a 16:9 slide on top and a bar of controls below it. The user can share that window in a call, or move
it to a projector and make it full screen. The keyboard is the presenter
view. The Write tab of My Panel shows the keys of `write-present.json`, and
the input bar shows the beat that speaks, with no tags. The bar always
shows and never covers the slide: the place and the cached audio on the
left, Previous, Play or Pause, Next, and Replay in the middle, and
Subtitles, the pace, and Close on the right. Each button is in the
accessibility tree for Switch Control and Voice Control. Esc, Command-W,
Command-., Shift-Command-Return, and Close stop the speech and bring the
papers back.

## Export

| Row | File | Needs |
| --- | --- | --- |
| Text | `<note-slug>.md` | nothing |
| Audio | `<note-slug>.mp3` | an ElevenLabs voice or the Dialogue voice |
| Video | `<note-slug>.mp4` | an ElevenLabs voice or the Dialogue voice, in the browser app |

`exportReason` says why a row cannot run yet, in the place of its own
description. A row that cannot run keeps its target and its place; a row that
disappears teaches the user nothing.

The words always save. A note is the user's own writing, and no service stands
between them and a copy of it.

**Audio** reuses the speech cache, so a note read aloud a moment earlier saves
without asking the service again.

`packages/app-ui/services/export.ts` saves each row as a download with
`downloadBlob`.

**Video** is rendered in the browser app, through `platform.device.renderVideo`.
`synthesizeTimed` in `apps/web/src/services/voice.ts` asks ElevenLabs for
the sound and the character alignment together; `alignmentToWords` and
`wordsToCaptions` cut that into captions of up to six words, and
`apps/web/src/services/video.ts` draws one 1080×1920 frame for each word and
joins them to the voice with `ffmpeg.wasm`. The frames and the join stay in
the browser. ElevenLabs gets the text of the note.

The Mac platform has no `renderVideo`, so the row names the browser instead of
hiding: `ffmpeg.wasm` reaches
its core through a blob URL, and the script policy of that window allows no
script from a blob URL.

## What is counted

A presentation records `note_present` and an export records `note_export` in
the existing analytics store. Neither is a provider call, so neither reaches
the spend report.

## Speech failure

Present advances only after successful speech. Stop invalidates pending cloud
audio so it cannot play later. On speech failure, Present pauses on the unread
chunk and shows a retry message. The user can restart the voice or read the
words on screen. Read aloud shows failures without adding transcript rows.
