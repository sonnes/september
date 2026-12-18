# September Web

September Web is the browser edition of the desktop application. Its application screens use the desktop routes, interaction rules, and visual structure. The browser also keeps its public landing page at `/`.

## Develop

Run these commands from `apps/web`:

```sh
pnpm install
pnpm dev
pnpm test
pnpm build
```

The development server uses `http://localhost:3009`. Run `pnpm lint` from the repository root. The production build writes a Vite SPA to `dist/`.

The tests of this app cover the routes, the prerender, the browser services,
and IndexedDB. They do not treat landing-page copy or CSS choices as
application behavior. The tests of the shared screens, and their axe checks,
are in `packages/app-ui/test/`.

## Every page names itself

Screens render a `<title>`, which React 19 lifts into the head. `Screen` in
`@september/app-ui/blocks/screen` does it for any screen built from it; a
screen with its own header writes its own, with the words that tell it apart —
`Family · Talk · September` for a space, `Thursday appointment · Family ·
September` for a note. The wording rule is `documentTitle` in
`@september/core/rules/titles`.

`index.html` keeps a plain `<title>September</title>`. It is what a tab shows
before the bundle mounts, and the prerender replaces it with the title each
prerendered page renders.

Public pages also get their own description, canonical URL, Open Graph and
Twitter metadata, and 1200 × 630 PNG card. `pnpm build` generates the cards in
`dist/og/` from Help titles and summaries or the public legal-page descriptions.
The homepage stays at `/og.png`. All cards use the homepage's indigo surface,
Noto Sans headings, and Lexend wordmark. No image server is needed.

A page in `PUBLIC_PAGES` with a `shareShot` gets a card with a screenshot. The
card shows the heading over the image from `public/`, on an indigo-50 panel.
The alt text of the card adds the alt text of the screenshot. `/keyboard` uses
`keyboard/type.webp`.

Run `pnpm test:build` after a build to check every public page and decode its
image. `pnpm brand:generate` still refreshes the committed homepage card and
icons. The retired `/api/og` URL redirects to `/og.png` on Vercel.

## Counting the public pages

Every page the browser app serves carries an Umami tag — the prerendered
public pages and the application shell alike. The desktop app carries none.
The build reads two variables and writes the tag into the pages it writes:

| Variable           | Holds                           |
| ------------------ | ------------------------------- |
| `UMAMI_SCRIPT_URL` | The address of `script.js`      |
| `UMAMI_WEBSITE_ID` | The site the counter reports to |

A build with neither writes nothing, so a local build, a fork, and a preview
report to no one.

Two details are load-bearing:

- **`data-auto-track="false"`.** Left to itself the script reads the address
  and the title of every page the user moves to, and a September address names
  the person the user talks to — `/spaces/amma/talk`, and a note slug is what
  they mean to say. Instead the router reports each page itself through
  `services/analytics`, under the path `rules/analytics` allows: the address
  as written for a screen that names nobody, and the shape of the route —
  `/spaces/$slug/talk` — for one that does. The title is replaced too, since
  it carries the same name. A guide slug and a provider name are ours, not the
  user's, so those are reported whole.
- **`crossorigin="anonymous"`.** The site is cross-origin isolated for
  ffmpeg.wasm, and `require-corp` drops a cross-origin script that arrives
  without a resource policy. Umami's script sends CORS headers but no resource
  policy, so without this attribute the browser blocks it and the counter is
  simply absent.

The tracker is loaded by the built HTML and driven from `src/`, both of which
belong to this app alone, so the desktop app reports nothing anywhere.

## The public pages are prerendered

`pnpm build` runs `scripts/prerender.mjs` after Vite. It builds the same
application for Node, renders every path in `PRERENDERED_PATHS`, and writes one
file per page:

| File                          | Served at               | Holds                           |
| ----------------------------- | ----------------------- | ------------------------------- |
| `dist/index.html`             | `/`                     | The landing page, already drawn |
| `dist/help/index.html`        | `/help`                 | Help, with every task listed    |
| `dist/help/<slug>/index.html` | `/help/<slug>`          | One guide each                  |
| `dist/app.html`               | every application route | The empty shell                 |

One file per page, because one cannot be all of them. A reader of `/` or of a
guide gets the words and the first paint without waiting for the bundle, and a
crawler gets them without running JavaScript at all. A deep link to an
application route gets the empty shell, so it never paints the marketing page
first.

`PUBLIC_PAGES` in `src/public-pages.ts` holds the public pages: the path, the
words of a shared link, and the page that the web app draws. The router and
the prerender both read it. Each page loads its code when the router opens it,
so an app route never downloads the landing or legal pages. `PRERENDERED_PATHS` in `src/rules/prerender.ts`
adds the guides from `HELP_GUIDES`, so writing a new guide prerenders it. A
page goes in `PUBLIC_PAGES` only when it renders without browser storage.

The markup is static: the browser mounts over it rather than hydrating it. The
title each page renders is moved into its own head, since a crawler reads the
head and not the body.

Each page is a folder index served by Vercel at the slashless path used by the app.
`vercel.json` sets `trailingSlash` to `false`. Missing assets fall through to
`app.html`. `src/prerender.test.tsx` checks the public markup and output paths.
See `docs/concepts/prerendered-pages.md`.

## Legal notices

`/privacy-policy` and `/terms-of-service` are public, prerendered pages.
They remain available before setup and link from the landing footer.
`src/pages/legal.tsx` contains their text and shared contact section.
`PUBLIC_PAGES` gives them to the router. They are web-only routes and do not change the shared application route contract.

The notices describe a personal open-source project in India. The terms follow
the root MIT `LICENSE`: broad reuse rights, no warranty, and no guaranteed
support. Applicable statutory rights remain intact. The privacy notice covers
local storage, optional providers, and website metadata. GitHub issues are the
public contact route; users must not post private information there.

## The keyboard page

`/keyboard` is a public, prerendered page for September Keyboard, the native
keyboard for macOS in `apps/keyboard`. The Mac section of the landing page links
to it. `src/pages/keyboard.tsx` holds the page, and its sections are in
`src/components/keyboard/`.

The download link takes the version from `apps/keyboard/Resources/Info.plist`.
`src/rules/keyboard-release.ts` reads `CFBundleShortVersionString` and gives
the DMG of the GitHub Release `keyboard-v<version>`. When the app gets a new
version, the link moves to the next release. The link works only after
`make publish` in `apps/keyboard` creates that release.

The screenshots and the animations are in `public/keyboard/`. The script
`apps/keyboard/scripts/landing-media.sh` renders them from the keyboard
snapshots. Each animation is an animated WebP at twice its width on the page,
and each one also has a WebP still. A reader with reduced motion sees the
still in place of the animation. To make the media again after a change to the
keyboard, run `make landing-media` in `apps/keyboard`.

`docs/research/2026-09-05-india-legal-review.md` on the `archive/old-docs`
branch records the legal sources and limits of this review. A software licence does not supply privacy consent or
exempt a personal project from applicable law.


## Brand assets

`pnpm brand:generate` draws the mark and the share card with `satori`, then
writes `logo.svg` to `packages/app-ui/public/`, and the favicons, the app
icons, and `og.png` to `public/`. Run it after a change to the mark, to the landing hero, or to the
words on the card, and commit what it writes.

The share card is 1200x630, the size every link preview expects. `index.html`
names it with an absolute URL, because a crawler does not resolve a relative
one. `src/share-card.test.ts` holds both to that.

## Routes

`createAppRoutes` in `@september/app-ui/routes` builds the route tree that the
web and desktop apps share. `src/router.tsx` gives it what only the browser
has: the `AppShell` sidebar, the landing page at `/`, and the legal pages. `getRouter(history)` takes a browser history in `src/main.tsx`
and a memory history in the prerender and the tests. `src/main.tsx` also calls
`countPages(router)`, so only the browser counts pages.

Setup runs once. An application route asked for before setup is finished
turns back to `/welcome`. A setup step asked for after it is finished goes on
to the first page of `APP_NAV`, `/spaces`. So the landing page's calls to
action, a bookmark, and the back button all land a returning user in the app.
`src/routes.test.ts` holds both directions, and opens every page and section of
the navigation.

`settingsReady` in `src/router.tsx` calls `loadSettings` from
`@september/app-ui/services/settings` once. A public page of `PUBLIC_PAGES`
mounts at once and does not open the database. For any other path,
`src/main.tsx` awaits `settingsReady` before it mounts the app. The setup steps
and the app pages also await it, so a move from a public page into the app
reads the settings first. If the browser denies storage, the error goes to the
console, and the app still opens.

The application routes are:

- `/spaces`
- `/spaces/$slug/talk`
- `/spaces/$slug/agent`
- `/spaces/$slug/notes`
- `/spaces/$slug/notes/$noteSlug`
- `/voice`
- `/help`
- `/help/$guideSlug`
- `/settings`
- `/settings/access`
- `/settings/writing`
- `/settings/usage`
- `/settings/data`

The `/` route opens the public landing page. Its calls to action open setup at `/welcome`, which sends a returning user on to `/spaces`. All hosting targets must return the application shell for a direct application-route request.

The landing page moves from the hero into the working Talk demo. Agent
customization has its own request-and-result section. Its preview shows the
phrases or note produced by the selected example. The complete Agent
conversation remains expandable.

Public copy calls writing-model features “AI assistance.”

The examples follow the About narrative: express opinions, change your mind,
make jokes, and create something. The hero proposes an idea; Talk shares a
reaction. Each Agent example has its own space: Doctor calls gets its setup,
Game night gets its phrases changed, and Work presentation gets its notes
organized for a Q&A. Family, friends, work, and game night each supply
different phrases, codes, and typing prompts. The note demo tells a
bedtime story, with family celebrations and project pitches as other examples. These examples use marketing-only data.

Spaces and saved phrases share one composer. Notes and Voice use native
expandable panels with keyboard support. Privacy and the founder story follow
the demos. Compact browser and Mac choices provide the final calls to action.

The Mac section presents the full desktop app with Apple Intelligence and an
alpha download. Its direct DMG link takes the version from
`apps/desktop/package.json`, so the link follows each desktop release. The DMG
is for Apple Silicon and macOS 14.2 or later. Apple Intelligence requires macOS
26 or later.

The landing sections demonstrate the real feature machinery on marketing-only
data: the phrase chapter runs `matchCode`, the Present chapter runs
`presentChunks`, and the Agent preview reads the demo tool arguments. Its
expandable conversation uses `@september/app-ui/blocks/agent-transcript`. A change to one of those
contracts changes the landing page too.

`/help` and `/help/$guideSlug` render the shared task-based Help screen. These
routes stay outside the finished-setup guard, so a direct Help link works
before setup is complete, and it is what lets the build prerender them. The setup sidebar also opens the setup guide inline
without navigating or changing the current answers. An unknown guide slug
returns to `/help`.

## Browser data

`src/services/repository.ts` owns one native IndexedDB database named
`september`. The database contains application rows, a separate
`agent_messages` transcript store, and a bounded speech-file cache.
`BrowserRepository` is the store of the platform. `browserRepository` opens the
database on its first call, and a failed open runs again on the next call.

Usage events stay for `USAGE_RETENTION_MS` from
`packages/core/rules/usage-summary.ts`, which is 90 days. A usage read deletes
the older events, and a backup leaves them out.

The first start imports data from the old browser databases. The import uses idempotent writes and validates the imported row identifiers. It then removes these databases:

- `app-user-account`
- `app-spaces`
- `app-messages`
- `app-documents`
- `app-saved-phrases`
- `analytics`
- `september-autocomplete`
- `september-audio`

The import also moves the old panel, dismissed-idea, audio-output, and space-mode settings from local storage. It removes the old keys after a successful import.

If another tab blocks database removal, the import keeps the `imported` state. The next start retries removal without another import.

Settings > Data downloads one versioned JSON backup. The file contains the
portable settings and all spaces, Talk messages, Agent messages, notes, saved
phrases, and usage events. It does not contain service keys, local audio
output, migration state, or the speech cache. Version 1 files remain valid and
restore with an empty Agent transcript.

The repository validates a selected file before it starts a write. It replaces
the portable settings and domain stores in one IndexedDB transaction. A failed
write aborts the transaction and keeps the existing data. The same file can be
restored in the Mac app. Import changes the retired `camera` panel tab from an
older desktop backup to `phrases`.

The Data screen shows a brief activity log during backup and import. It reports
progress, skipped-entry counts, and errors. Each attempt starts a new log.
A successful import reloads the app and clears the log.

## Browser services

The browser uses the Web Speech API for the system voice. A system voice does not create an audio file.

ElevenLabs speech files use a cache key made from the text and every sound setting. The repository splits each file into 1 MiB chunks. The cache holds at most 100 MiB and evicts whole least-recently-used files before each write, oldest first through the `accessed_at` index. A read uses a read-only transaction, and a later write that the read does not wait for refreshes the access time. A cache failure does not prevent new speech from playing.

`voice.stream` in `src/services/voice.ts` speaks an ElevenLabs sentence from the HTTP text-to-speech stream as 24 kHz samples, which play while the rest arrives. After the sentence plays, the speech cache keeps it as a WAV file, and the write never holds up the speech. A kept WAV file, or the MP3 file of an export, plays without a request. If the request fails before the first sound, the system voice speaks the sentence. `voice.synthesize` still makes the MP3 file of an export. See `docs/concepts/streaming-voice.md`.

For the ElevenLabs Dialogue voice, `voice.stream` sends the sentence to the Text to Dialogue stream with `eleven_v3` instead. With `eleven_v3_conversational`, it uses the Text to Dialogue socket. Each chunk of samples plays on one `AudioContext` while the rest of the sentence arrives. A complete sentence is kept in the same cache as a WAV file. If the voice breaks after its first sound, the system voice does not repeat the sentence. A text of more than 2,000 characters goes in parts, one request after the other. See the Dialogue voice section of `docs/concepts/streaming-voice.md`.

A note presents and exports from its own screen. The shared export service saves the words as `.md` with nothing configured, the voice as `.mp3` from the speech cache, and a 9:16 `.mp4` with word-synced captions. `synthesizeTimed` in `src/services/voice.ts` asks ElevenLabs for the sound and the character alignment together and caches both in the same bounded store. `src/services/video.ts` draws every frame on a canvas and joins them to the voice with `ffmpeg.wasm`, which needs the cross-origin isolation headers in `vercel.json`. Video assembly stays in the browser; cloud speech requests still send text to ElevenLabs. See `docs/concepts/note-present-export.md`.

OpenRouter and ElevenLabs calls go directly from the browser. `src/services/providers.ts`
keeps their keys in IndexedDB. It reads them once and holds them in memory until a write of the keys or a restore, so a request needs no transaction. Setup stores one default writing-model setting. Every AI text
request uses this setting. If the separate Suggestions setting is not null,
Suggestions use it.

AI Assistance settings have independent switches for automatic suggestions and
phrase generation. Both default to on. AI suggestions wait for an edit that
ends in whitespace, `. , ! ? ; :`, or the `]` that ends an audio tag, then
wait 200 ms. Local word completion
still responds to each letter. Setup writes run in order and notify mounted
generation hooks after a successful save. Portable backups preserve both switches.

The shared writing service in `@september/app-ui/services/ai` reaches OpenRouter through `@earendil-works/pi-ai`. It
loads the client on the first call that needs a model, so a reader who only
opens the landing page or a Help guide never downloads it. The client knows
the published rates of the models it lists, which is where a recorded cost
comes from; a model it does not list still runs, and records no cost rather
than a wrong one.

Automatic suggestion and phrase requests send the `FREE_MODELS` list as
`models`, with no `model`, including Suggestions overrides that select
Automatic. OpenRouter uses the first model in the list that answers. Named model selections retain
their model ID. Requests preserve JSON response settings.

The space Agent uses OpenRouter's tool-calling request shape.
When the model choice is Automatic, the Agent uses `openrouter/free` so
OpenRouter selects a currently available free model that supports the tools.
Its tool definitions are fixed by core. A delete or an invalid call waits for
approval, and every other write runs at once. Its
transcript never enters Talk history or speech. An Agent turn streams: its
words reach the screen as they arrive, and the stored row replaces them when
the turn ends.

CAUTION: Browser scripts on this origin can read these keys. The desktop app gives stronger protection because it stores keys in the macOS Keychain.

Apple Intelligence and September Microphone are not available in the browser.
The interface shows their unavailable state in the desktop UI positions.

## Source layout

```text
src/
├── platform.ts   the browser platform that the shared code reaches
├── components/   the sections of the landing page and the keyboard page
├── pages/        the web-only home, keyboard, and legal pages
├── rules/        the prerender and analytics rules of the web
├── services/     IndexedDB, voices, audio output, provider keys, video, OAuth, analytics
├── public-pages.ts  the pages anyone can open, for the router and the prerender
└── test/         the setup file of the tests
```

The root workspace supplies the common source:

- `packages/core` owns pure rules and autocomplete.
- `packages/ui` owns design tokens and generic primitives.
- `packages/app-ui` owns application layouts, blocks, and screens.

The shared UI imports the browser platform from `@platform/adapter`. TypeScript
and Vite map it to `src/platform.ts`. Vitest maps it to
`@september/app-ui/test/platform`, an in-memory platform that
`src/test/setup.ts` resets before each test.

## Speech and unfinished words

Stop invalidates pending speech as well as stopping playback. A cancelled
cloud result cannot play or trigger system fallback. An already submitted
provider request can still complete and incur charges. Speech failures show a
retry message. Present pauses on an unsuccessful chunk instead of advancing.

Talk saves unfinished words per space in local settings (`talk-draft:<id>`),
and the mood of the space in `talk-mood:<id>`.
These drafts are device-local and are not included in portable backups.
A successful message save clears only the draft that was sent; later edits
remain. Pending or failed saves show their state and offer retry on failure.

Note text and titles start saving on each edit. Writes through the note-update
hook run in order within a space. Browser close/reload warns while a save is
pending or failed. Closing the Mac panel only hides it, so a pending save goes
on. Quitting the Mac app does not wait for a save. A forced quit, crash, or power loss before a write finishes can still lose it.

The Welcome screen includes a Terms & privacy summary before personal details
or service connections. It summarizes local storage, optional providers, and
the MIT terms. Full policies open in the browser while setup stays in place.
Get started advances to About you; it does not record consent to optional processing.

## Connect OpenRouter

Choose Connect OpenRouter in setup or Settings, then authorize September in
the new browser window. The PKCE verifier stays in memory. The callback at
`public/oauth/openrouter.html` contains no analytics or application bootstrap;
it clears the authorization code from the address and sends it to the waiting
window through BroadcastChannel. The checked key is saved in IndexedDB.
Cancel or retry if authorization does not finish within five minutes.

The callback must be served as a static file on the same origin as the app.
Vercel adds no-store and no-referrer headers for `/oauth/*`.

The application sidebar starts collapsed at every desktop width. The toggle
expands it; resizing preserves that choice.

Help screenshots live in `packages/app-ui/public/help/`, and both apps serve
them through `appConfig` in `vite.shared.ts`. Browser captures
use the 1376 × 1032 iPad landscape viewport at 2× pixel density. Captions
identify the browser UI. The shared guides place close-ups beside steps and
open screenshots in a keyboard-accessible dialog. The catalog records capture
widths to keep small details readable without stretching them.
