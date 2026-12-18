# September Desktop

The signed DMG targets Apple Silicon and macOS 14.2 or later.

September Desktop is the Tauri edition of September, in one floating window,
the panel. It renders the workspace's shared application UI and supplies
macOS services through Tauri. The Rust backend also provides local text
generation through a bundled apfel sidecar on supported Macs.

The UI uses Tailwind CSS v4, shadcn/ui primitives, and TanStack Router.

## Where the UI code is

The root workspace owns the application UI. This app owns the route bootstrap
and the services that connect that UI to macOS.

| Directory                  | Holds                                                                                                                                                      | Rule                                                 |
| -------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------- |
| `packages/app-ui/layouts/` | Layouts | The component renders an `<Outlet/>`. |
| `packages/app-ui/pages/` | Route screens | `packages/app-ui/routes.tsx` names it. |
| `packages/app-ui/blocks/` | Parts that two or more pages or layouts use | Two or more pages or layouts use it. |
| `packages/app-ui/services/` | The services that both apps share | Both apps share it, over the platform. |
| `src/platform.ts`          | The Mac platform: `store`, `voice`, `providers`, `writing`, `device`, `capabilities`                                                                       | It speaks to Rust.                                   |
| `src/commands.ts`          | Every Tauri command, with its arguments and its answer, `call`, and `callRaw`                                                                              | Every call to Rust goes through it.                  |
| `src/window.ts`            | The panel window and the saved path                                                                                                                        | Only the desktop has it.                             |
| `src/services/gaze.ts`     | The camera session of the eye tracker                                                                                                                      | Only the desktop has it.                             |
| `packages/core/`           | autocomplete and platform-independent rules                                                                                                                | Both web and desktop import the same implementation. |
| `packages/ui/`             | Tailwind theme and shadcn primitives                                                                                                                       | A token or primitive has one source.                 |
| `src/rules/`               | `eye-tracker`                                                                                                                                              | A rule of a desktop-only screen.                     |

Shared UI imports the platform from `@platform/adapter`. TypeScript and Vite
map that alias to `src/platform.ts`. This keeps SQLite, Keychain, speech, and
native-media calls outside the shared screen package. See
`packages/app-ui/README.md`.

## Move through the app

The app has one window, the panel. Its label is `panel`. It opens at 834×1194,
the 11-inch iPad portrait size. The minimum size is 400×560.

The panel floats above other apps, including an app in full screen. It shows on
every macOS desktop. If the user turns off Float on top in Settings > Panel,
the panel is a normal window. See
[the floating panel](../../docs/concepts/desktop-floating-panel.md).

The panel starts hidden. At boot, `src/main.tsx` shows it with `panel_show`.

`createAppRoutes` in `packages/app-ui/routes.tsx` builds the route tree. The
root route holds an outlet only. Below it are two layouts, so a setup step
never wears the panel chrome, and an app screen never wears the setup sidebar.
`src/main.tsx` gives the tree the panel shell, the `/` redirect, `/eyetracker`,
and `/settings/panel`. The two Mac pages load through `lazyRouteComponent`
when they open, so the first chunk of Talk does not hold them.

| Layout | Component                                                    | Routes                                                                                                                                                                                                                                                                                                         |
| ------ | ------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Setup  | `OnboardingLayout`, `packages/app-ui/layouts/onboarding.tsx` | `/welcome` `/choose` `/profile` `/connect` `/finish`                                                                                                                                                                                                                                                                     |
| Panel  | `PanelShell`, `packages/app-ui/layouts/panel.tsx`            | `/spaces` `/spaces/$slug/talk` `/spaces/$slug/notes` `/spaces/$slug/notes/$noteSlug` `/spaces/$slug/agent` `/voice` `/voice/clone` `/eyetracker` `/help` `/help/$guideSlug` `/settings` `/settings/access` `/settings/writing` `/settings/usage` `/settings/panel` `/settings/data` `/settings/connections/$provider` |

`/` redirects to the opening path. A setup step asked for after setup is done
goes to the first page of `APP_NAV`, `/spaces`. The bootstrap gives `PanelShell` one callback,
`onHide`, which calls `panel_hide`.

`APP_NAV` in `packages/app-ui/navigation.ts` lists the pages for the
capabilities of the Mac: Spaces, Voice, Eye tracker, Help, and Settings. The More menu of the panel
header lists them. All of them except Eye tracker use the same screens as the
browser app.

Help uses the shared task catalog at `/help` and one stable guide slug at
`/help/$guideSlug`. Both Help routes use `PanelShell` but stay outside the
finished-setup guard. The setup sidebar can open the setup guide inline without
leaving the current step or changing its answers. An unknown guide slug returns
to `/help`.

Before the first render, `src/main.tsx` awaits `loadSettings` and reads the
`lastPath` setting. If `lastPath` cannot be read, the app opens on the first
screen. If the login name cannot be read, the rows belong to `local-user`. Setup
runs one time. During setup, the panel is a normal
window with a Dock icon. See
[Show and hide the panel](../../docs/concepts/desktop-floating-panel.md#show-and-hide-the-panel).
The last step keeps its answers in the `setup` setting, then opens the first
page of `APP_NAV`, `/spaces`.

The app comes back where it was. The router keeps each arrival in the
`lastPath` setting, and `/` reads it. `openingPath(saved, spaces, capabilities)`
in `packages/core/rules/navigation.ts` owns the rule. It gives the saved path only when the path
is exactly one of these pages:

- A Talk, Notes, note, or Agent path whose space exists.
- A page of `APP_NAV`, or `/voice/clone`.
- A settings section.
- A connection page of a known provider.
- A Help guide that exists.

Else `openingPath` gives Talk of the space with the highest `updated_at`. With
no spaces, it gives `/spaces`. A setup step and an address that names no screen
never decide where the app opens.

The macOS app and the panel are named `September`. Each screen sets the
document title, such as `Amma · Talk · September`, and `main.tsx` copies the
document title to the window of the Mac.

`isSetupDone` in `packages/core/rules/onboarding.ts` owns that rule: setup is done when it
holds a name and a mode. The app layout reads the same rule, so an app screen
opened before setup turns back to `/welcome`.

To run setup again, erase the `setup` setting.

### The panel header

`PanelShell` provides `PanelContext`, so `useChrome` gives `"panel"` and the
screens draw no screen header and no dock. The panel header takes their place. See
`packages/app-ui/README.md`.

| Path              | Left         | Middle                                         | Right |
| ----------------- | ------------ | ---------------------------------------------- | ----- |
| A space-mode path | Space button | The Talk, Notes, and Agent switch              | More  |
| Any other page    | Back         | The title of the `APP_NAV` page of the path    | More  |

For example, `/settings/writing` shows the title Settings. Back goes to the
last space-mode path that the panel showed. If no such path exists, Back goes
to `/spaces`.

The More menu lists the space items on a space-mode path: Phrases, Voice
controls, Rename space, and Delete space. Below them, it lists each page of
`APP_NAV`. The space switcher sheet lists the spaces, All spaces, and New
space. All spaces opens `/spaces`.

The space sheet with the model and the sliders is named Voice controls. This
name keeps it apart from the Voice page. With no spaces, a space-mode path
shows `No spaces yet` and New space. The other pages show as usual.

The layout of a screen follows the width of the panel. See
[Width tiers](../../docs/concepts/desktop-floating-panel.md#width-tiers).

### Keys

| Key                               | Where               | Action                                                                                           |
| --------------------------------- | ------------------- | ------------------------------------------------------------------------------------------------ |
| Control-Option-Space              | Any app             | Shows the panel. If the panel is visible and is the key window, the key hides it.                |
| Command-K                         | Panel               | Opens the space switcher                                                                         |
| Command-Option-1, 2, 3            | Panel               | Opens Talk, Notes, or Agent of the space                                                         |
| Command-P                         | Panel               | Opens Phrases                                                                                    |
| Command-Shift-V                   | Panel               | Opens Voice controls                                                                             |
| Command-Shift-O                   | Panel, Talk         | Opens the sound output menu                                                                      |
| Command-Delete                    | Panel               | Clears the draft                                                                                 |
| Command-?                         | Panel               | Opens `/help`                                                                                    |
| Escape                            | Panel               | Stops the voice. Else closes the open sheet or menu. Else, with an empty draft, hides the panel. |
| Control-1 to Control-5, Control-0 | Panel, compact tier | Sets the mood. Control-0 clears it.                                                              |

`PanelShell` binds the panel keys. Rust registers Control-Option-Space.
Another app can own the key. Settings > Panel then shows a warning, and the
menu bar item still shows the panel.

### The Dock and the menu bar

The float choice decides the Dock icon. See
[Show and hide the panel](../../docs/concepts/desktop-floating-panel.md#show-and-hide-the-panel).
The menu bar item shows the September keycap.

The close button of the panel hides the panel. The app keeps running, and the
draft stays. Quit September in the menu bar item quits the app.

A click in the panel makes September the active app. A call app then loses key
focus, but the call and its sound continue.

## Talk in a space

A space keeps the words that the user says to one person or in one place.
`/spaces` lists them. `/spaces/$slug/talk` opens one. A new one is made from
the list or from the space switcher, and there is no route between the press
and the space.

The list shows the spaces, most recently used first. Each row gives the title
and the time of the last message. A search field keeps the rows whose title
holds the words that the user types.

The plus makes the space and opens it. Nothing is asked first: a user who
types by switch should not have to write a paragraph before September will give
them somewhere to write it. The space takes the default name and opens in Agent,
where it is set up — or in Talk, when no writing service is connected and there
is nothing that could ask.

A space with no description and an empty Agent transcript has still to be told
what it is for. `spaceNeedsSetup` is that state. Agent asks the one question —
what is this space for? — and the words of the user become the note of the
space. It writes through the same `Composer` as every other mode, so the word
tiles, the codes, the stripe, undo, and delete-last-word are all here.

`NEW_SPACE_OPENERS` sits with the question: a way in for a user who does not
know what to write. Three openers name the three kinds of space — a person, a
place, a subject — and each stops mid-sentence, so the stripe and the word
tiles carry on from there. A press starts the first sentence, and after that it
starts the next one. The row stays while the question does, so a press never
unmounts the button that was pressed.

No example here names anyone. September does not know who the user speaks to,
and an example that guesses at a sister reads as though it did. This is the
surface that asks for the most free typing in the app, and it must not be the
one that charges full price for it. The space has no words of its own yet, so
the engine reads `NEW_SPACE_CONTEXT` instead, and takes the words the user has
said in every other space for its history.

The turn that follows is the space setting itself up. It reads the space, names
it with `configure_space`, puts its own description under the words of the user
after a blank line, and writes the first phrases with `change_phrase`. The
words of the user stay at the top of the note, and nothing writes over them.
Nothing waits: the words reach SQLite before any model answers, so a service
that never replies leaves a space that still says what it is for.

A space nobody has named is `Untitled`, and the ones after it count up —
`Untitled 1`, `Untitled 2`. The number comes from the names that are free, not
from how many spaces there are, so a deleted space gives its number back rather
than leaving a gap that grows. A name that promises nothing is the right one to
carry for the few seconds before the agent writes a real one.

Every title goes through `freeTitle` first: the default name, the name the
model writes, and the name the user types in the header. Two spaces with one
title share one address, and that address then opens the wrong space. A model
title that is taken is dropped for the default name, because the user never
chose it. A rename that is taken is refused and said out loud, because the user
did.

A space nobody has described keeps its default name. A Talk screen with no
messages and no note offers `Tell September what this space is for`, which
opens the About tab — that space is the one that most needs it, and About is
otherwise a long way to walk for something the user was never told mattered. A
space with a note but no phrases yet gets them from `useSyncPhrases`.

Naming a space moves its address, and the first turn of a new one does exactly
that while the user watches. `useSpaceBySlug` is why they stay in it: the
screen says which space it was already showing, and `spaceForSlug` follows the
rename instead of reading the address as a stale link. `openingPath` still
refuses the address an older version used for the form.

Delete asks first. Deleting a space deletes its messages too, so a dialog with
a red button holds the action. In the panel, Rename space and Delete space are
in the More menu.

The slug is the title of the space, and it holds no identifier. A stale slug
goes back to the list. A new title moves the address with it. Two spaces cannot
share a title, because one slug must name one space.

The Talk screen has four parts, from the top:

1. The panel header. It holds the space button, the mode switch, and the More
   menu.
2. The history. A card holds the newest messages that fit whole in the
   space, up to 8, newest last. A small panel shows fewer. When not even the
   newest message fits, the label row shows a "See all (N)" key. Each row shows
   the time of the message. Press a message to speak it again. See all shows
   the pages of 8 messages in place of the suggestions. Back to suggestions,
   or Escape, closes the pages.
3. The suggestions and the word row. See [Say more with fewer keys](#say-more-with-fewer-keys).
4. The composer. It has the text field, undo, delete last word, clear, the
   mood keys, the headphones key, and Speak. The Enter key speaks. Shift and
   Enter make a new line. The mood of a space is kept in the
   `talk-mood:<id>` setting. See `docs/concepts/audio-tags.md`.

While Speak plays a sentence, the speaking card shows below the messages, and
the focus stays in the field. Stop, or Escape, stops the voice. If the focus is
on the card, Write next or a typed letter moves the focus to the field while
the voice goes on. Under the composer, a line shows the keys that work now.

In the compact tier, the composer folds. See [The panel header](#the-panel-header).

`packages/core/rules/spaces.ts` owns the rules that a test can read: the slug, the page, the
unique title, and the word that delete removes.

`packages/app-ui/services/data.ts` holds every read and every write of a space or a message. It uses
TanStack Query over the store of `src/platform.ts`, which calls the Rust commands. The owner of each row is the login name
of the operating system, which setup keeps in the `setup` setting. A Mac with
no login name gives the rows `LOCAL_USER` from `packages/core/rules/settings.ts`.

The composer keeps its text until SQLite accepts the message, so a failed write
loses no words.

Three writers change a space, and each one knows only its own fields: the user
renames it, a model writes the name and the note, and the phrase sync counts
the messages. Each writer holds a copy of the row from the moment it started,
so a whole-row write puts back the fields it never meant to touch. `space_patch`
changes only the fields it is given, in one statement.

### Where the sound comes out

The audio selector beside Speak is a headphones key. Its menu lists every output of this Mac. It moves both
voices to the output the user chooses without changing the macOS sound output.
September keeps the device UID in its SQLite settings. If that device is not
connected, September follows the current macOS output until it returns.

The selector also controls `September Microphone` for calling apps. It remains
visible on a Mac with one output so the microphone control stays available.

`src-tauri/src/audio.rs` reads the outputs from CoreAudio. The browser cannot
do this job: WKWebView holds `setSinkId`, but `navigator.mediaDevices` lists no
output device until the user grants the microphone, and September must not ask
for a microphone to name a speaker. Native system speech, cloud-voice streams,
and cloud-voice files all pass through a September-owned `AVAudioEngine`. Its output audio unit uses
the chosen device without writing the system default.

Native speech startup returns audio engine exceptions as errors. A failed
cloud-voice startup uses the existing system-voice fallback.

## Write a note

A space has three modes. Talk is for one sentence, said now. Notes is for long
text that the user writes over minutes or days, and hears back later. Agent is
a separate conversation that can read the space and propose changes.

`/spaces/$slug/notes` opens the note the user changed last.
`/spaces/$slug/notes/$noteSlug` opens one note by name. The mode switch in the
panel header moves between all three. The space switcher opens the chosen space
in the mode the user is in.

September keeps the mode of each space, by space id, in the `space-modes` setting.
The space list opens each space the way the user left it. A new space starts
in Agent, where it is set up, unless no writing service is connected.

The screen has these parts, from the top:

1. The panel header. The same one that Talk has.
2. The list of notes: About, then each note with its name, its first line,
   and its time, and New note. Below 52rem the list and the note take turns,
   and the note has a Notes back key.
3. The title, in the Fraunces serif. A note with no title of its own shows
   `Untitled note`.
4. The note. A document of Markdown lines. Each line shows its format, and
   the line that has the caret also shows its Markdown.
5. The reading bar: Read aloud, Present, Suggestions, and a More menu with
   Export and Delete note.

The words go in at the caret. On the first typed key, the writing tools open
under the caret line: the style keys, Undo, Delete last word, Hide, and the same
suggestion stripes as Talk. Escape or Hide closes them. ⌘J opens them with no
typed key. `NoteDocument` in `packages/app-ui/blocks/note-document.tsx` is the
editor, and the line rules are in `packages/core/rules/note-document.ts`.

The word engine reads the note in Notes mode, not the spoken messages, so the
words it offers follow what the user is writing.

The note starts saving text and title edits immediately. There is no Save button, because a user who types
slowly must never lose words to a button they did not press.

The note has two writers: the field and the agent. The field takes the new
text whenever it holds nothing unsaved, so words from the agent show at once
and are never written over.

The first save gives the note a name, from its first six words. A name the
user typed is never replaced. A new name makes a new slug, so the address
moves with it.

Read aloud speaks the note in the chosen voice. It removes the markup
first, so a voice says `Monday`, not `# Monday`. It writes no message, and the
transcript of the space does not change.

Delete asks first, in a dialog with a red button.

`packages/core/rules/notes.ts` owns the rules that a test can read: the name from the words,
the slug, and the text a voice says. `packages/app-ui/pages/notes.tsx` holds the screen.

The store of `src/platform.ts` reads and writes a note through `note_list`, `note_get`,
`note_put`, and `note_delete`. `note_put` writes one complete row, so
`useUpdateNote` reads the row first and changes only the fields it carries.
Deleting a space deletes its notes, in the same transaction as its messages.

Both apps keep markdown in the same `content` column, so the rows stay the
same.

### Present and export

The reading bar below the note holds Read aloud, Present, Suggestions, and a
More menu with Export and Delete note.

Present opens `PresentOverlay` from `packages/app-ui/blocks/present.tsx` over
the panel. When the overlay opens, it calls `fullScreen(true)`, and the panel
fills the screen. When the overlay closes, it calls `fullScreen(false)`, and
the panel goes back to its size and place. A quit during Present also gives
the panel back its size and place before the app saves them. `fullScreen` calls `panel_present`,
which uses `set_simple_fullscreen`, so Present makes no new macOS desktop. The
note fills the screen one chunk at a time, in one of seven tones, spoken in the
chosen voice. When the sound stops the next chunk rises, which is the whole of
the timing: `speak()` resolves when playback ends. With no voice configured the
stage still runs, and the presenter advances by hand.

Thirds of the stage move back, hold, and on. The keys are `←` `→` `Space`
`Home` `End` `Esc`. The tone and the spoken or silent mode are kept in the
`present` setting.

Export saves the note as `.md` always, and as `.mp3` with an ElevenLabs voice.
`packages/app-ui/services/export.ts` saves both with `downloadBlob`. The panel
accepts each download and saves it in the Downloads folder of the user. A
name that is taken gets " (1)". The file is made on the Mac and goes nowhere
else. Audio reuses the speech file
that a voice-over already made.

Video is made in the browser app for now, and the row says so instead of
hiding. The Mac platform has no `renderVideo`: `ffmpeg.wasm` reaches its core
through a blob URL, and the script policy of this window allows no script from
a blob URL.

`packages/core/rules/present/` owns the chunking, the tones, the font fit,
and the caption timing. See `docs/concepts/note-present-export.md`.

### Copy the notes to September Keyboard

Settings > Data has the key Copy notes to September Keyboard. The section
shows when the platform has `platform.device.copyNotesToKeyboard`, which only
the Mac has. One press
copies each note as a Markdown file into `~/Documents/September`. September
Keyboard shows the files of this folder in Write. The notes stay in the
desktop app.

The status line under the key gives the number of files and the folder. If
the copy fails, an alert gives the cause. See
[Space notes](../../docs/concepts/space-notes.md#copy-the-notes-to-september-keyboard).

### The note of the space

The first row of the notes list is About. It opens the note of the space, which
says who the user speaks to here and why. Every suggestion and every phrase of
the space reads it, so a change here changes the words that the app offers.

A model writes this note one time, on the first turn of the space, from the
words the user gave it. `space_patch` keeps it in the `context` column. A note that the
user wrote is never replaced. A title that the user typed stays.

The About note saves on each edit, with no Save button. The writing tools under
the caret write here too, so a user who cannot type fills this note with the
word tiles.

The tab is state, and not an address. The app cannot open on it, and a reload
returns to the last note. Give the tab an address when a user asks to link to
one.

### The right rail

A rail of icons stands at the right of Talk, Notes, and Agent, in a card of its
own beside the screen. In the panel, the rail shows in the wide tier only. In
the other tiers, Phrases and Voice open as sheets below the panel header. It holds two buttons: Phrases and Voice. A press opens a 320px
card. Phrases holds the phrases of the space and the shortcut ideas from
repeated messages. Voice holds the ElevenLabs model and the three sliders that
shape the sound.

The sound belongs beside the conversation. A voice that reads too fast is
heard while talking, and a user who must leave the space to mend it loses the
sentence they were writing.

The service and the list of voices are not in the card. A service is chosen
once, and an account holds a hundred voices, each one to be heard before it is
taken. Both stay on `/voice`, which has the room.

A press on the open tab closes the card. A press on the other tab moves the
card to it. Escape closes the card and leaves the rail. September keeps the
answer — the tab and whether the card was open — in the `panel-open` setting,
so the card comes back the way it was left. The `panel` setting in
`packages/app-ui/services/settings.ts` holds the same answer while the app runs, because Talk and Notes each draw their own rail and
a mode switch must not undo a press. The setting held a plain `true` or `false`
while Phrases was the only tab, and `panelStateFrom` still reads that answer.

`packages/core/rules/panel.ts` holds the tabs and the rules of the saved state, where a
test reads them without a renderer. `packages/app-ui/blocks/space-panel.tsx` holds the
rail, `packages/app-ui/blocks/phrase-panel.tsx` the phrases card, and
`packages/app-ui/blocks/speech-settings.tsx` the voice card. `RightPanel` in
`packages/app-ui/blocks/screen.tsx` puts them beside the screen: the shell renders a slot as a
sibling of the inset, and the rail goes through it. `PanelShell` renders the
slot in the wide tier only. A rail drawn inside the
screen would share the one white card of the inset, and the design gives the
rail a card of its own.

## Offer the next word

A person with ALS types slowly. Each word that the app offers is a word that
the user does not type. This is the first measure of the app.

`packages/core/autocomplete/` holds the engine, and both apps import it. It
reads no file and calls no service.

The engine blends three models of the words that come next:

| Layer | Weight | What it learns                                            |
| ----- | ------ | --------------------------------------------------------- |
| base  | 1.0    | The seed words in `packages/core/autocomplete/corpus.ts`. |
| user  | 2.0    | Every message that the user sends, in every space.        |
| space | 3.0    | The messages of the space that is open.                   |

The weight of a space starts at zero and grows over its first 500 words. A new
space with three messages must not speak over the other two layers.

Beside those three layers is a word list. `packages/core/autocomplete/dictionary.ts`
holds the 5,000 most frequent words of spoken English, in order of frequency.
The list goes to the prefix index only, never to the n-gram model, because a
flat list holds no real pairs of words.

The two kinds of material do different work. The sentences teach the model
which word comes after which. The list makes sure that a part-written word
always has candidates. The sentences alone cover less than half of the 300
commonest words in English, so `nur`, `bed`, and `sorr` gave nothing before the
list arrived.

Measured on 30 care requests that the engine never saw, the sentences alone
save 37.6% of keystrokes. With the list, they save 47.8%.
`packages/core/autocomplete/savings.test.ts` holds a floor under both numbers.

Rebuild the list with `node scripts/build-dictionary.mjs` from
`packages/core`. Both apps use the file it writes. It removes slurs and strong obscenity, because a
wrong tap speaks the word aloud. This blocks the list, not the user: the user
layer still learns every word that the user writes.

`packages/core/autocomplete` holds the two rules that a test can read:

- `suggestionsFor(engine, text, spaceId)` gives the words to show. A space or a
  mark of punctuation at the end of the text asks for the next word. If the
  text stops in the middle of a word, it asks for the spellings of that word.
- `applySuggestion(text, word)` gives the text after the user takes a word. A
  word always ends with a space, which saves one more keystroke.

`packages/app-ui/services/suggest.ts` holds the engine and gives it the messages. A screen calls
`useSuggestions(spaceId, draft)`.

The engine learns again at each start. This costs about 6 ms for the seed words
and the word list. Keep a snapshot in SQLite only if a measurement shows that
the start became slow.

## Say more with fewer keys

Above the composer is a row of ready words for each suggestion. A press on a
word takes the sentence up to that word. This is the reason the app exists.

The rows come from four places. The order follows the composer.

With nothing typed, the stripe shows what the user keeps:

1. The saved phrases of the space.
2. The sentence starters of the space.
3. The writing service, which fills the rows that are left.

Once a sentence starts, the rows that follow the typed words come first:

1. The past messages of the space that start with those words.
2. The writing service.
3. The saved phrases and the starters that start with those words.

A short code at the caret goes above them all, in every state.

A one-word phrase draws as a chip, and not as a row. `stripePhrases` caps the
rows after it drops those phrases, so a one-word phrase never takes the place
of a row.

`packages/core/rules/stripes.ts` and `packages/core/rules/phrases/` hold the rules. Both apps
use them.

A code is a short name for a phrase: `ty` gives "Thank you". Type it and the
phrase comes to the top of the rows. A code is 2 to 5 letters, it is never a
word the user might type, and it is never the same as another code. The app
makes a code with `generateCode`. A model never chooses one.

A phrase is pinned or not:

| Pinned | Where it comes from | What happens to it             |
| ------ | ------------------- | ------------------------------ |
| Yes    | The user kept it    | It stays. Nothing replaces it. |
| No     | A model wrote it    | The next writing replaces it.  |

A model writes the phrases when a space holds its first message or its note,
and again after six more messages. The first turn of a new space writes them
with `change_phrase`. `useSyncPhrases` does it for a space that reaches Talk
without phrases. A model that writes nothing leaves the count alone, so the next message
tries again. `phrase_replace_ai` erases only the rows that are not pinned, in one
transaction, so a phrase the user relies on cannot be lost. The first space
starts with three pinned phrases, so the rows are never empty.

The right rail of a space opens the Phrases panel. It wears the layout of the
web app: one line for one phrase, the kept rows above the written ones, and a
form above them both that adds a phrase and its code. A press on a phrase puts
it in the composer. A code shows as a badge, and the badge opens a small field
that Enter keeps and Escape leaves.

Below the rows are shortcut ideas: words the user typed five or more times,
with a code ready. `mineShortcuts` counts them locally, with no model, so they
work in privacy mode. An idea the user turns down is kept in a setting and
never comes back.

Nearest the composer is the word row. It offers the next word, or the endings
of the word that the user started. The engine in `packages/core/autocomplete/` learns
from the messages of the user, so it needs no service and no wait.
`applySuggestion` knows a part-written word from a finished one, so the screen
never splits the text itself.

Each row reads differently. The colour of the tiles and the mark at the start
of the row say the same thing, so a user who does not read colour still knows
what a row is. The mark has the colour of its tiles.

| Row            | Tile colour    | Mark                   | The key at the end |
| -------------- | -------------- | ---------------------- | ------------------ |
| A code         | Strong indigo  | The code               | Speak, solid       |
| A phrase       | Indigo         | A pin, solid when kept | Speak              |
| An opening     | Indigo, broken | Two arrows             | Take the opening   |
| A past message | Teal           | A clock                | Speak              |
| From a model   | Grey           | A sparkle              | Speak              |
| A word         | Warm           | none                   | none               |

While a request to the writing service is open, a "Writing" status shows beside
the Suggestions label. The rows that need no model show at once, and the rows
of the model join them when the answer comes.

A pin is solid when the user keeps the phrase, and it is an outline when a
model wrote it. The panel uses the same two shapes, so one phrase reads the
same in both places. `isKept` in `packages/core/rules/phrases/rows.ts` answers the question,
because a stripe carries text only and not the row it came from.

The sizes come from `TILE` in `packages/core/rules/stripes.ts`, the same numbers the web app
uses. `tileScale` makes every tile smaller together, so the widest row stays on
one line. It counts the letters, the padding of each tile, and the line around
it, against the width that a `ResizeObserver` reports. The web app measures
each word with a layout engine instead. A row that is still too wide scrolls,
so no tile is ever out of reach.

A hover marks the tiles that a press would take, from the start of the row to
the tile under the pointer.

A user with no writing service still gets the phrases, the starters, the
codes, the rows from past messages, and the word row.

## Hear a voice

`packages/app-ui/services/speech.ts` gives every voice one interface. A screen calls `speak(text)`
and does not know which service answers.

| Voice        | How it speaks                                                    |
| ------------ | ---------------------------------------------------------------- |
| `system`     | The native process uses the macOS system voice. No file, no key. It reports each word as the word sounds, so the screen marks it. |
| `elevenlabs` | Rust streams 16-bit samples from the ElevenLabs speech stream. The native process plays each chunk. |
| `dialogue`   | Rust streams Eleven v3 from the Text to Dialogue stream, or Eleven v3 Conversational from the Text to Dialogue socket. The native process plays each chunk. |

Spoken messages now leave the native process. This path lets the Core Audio
process tap receive both voices. Voice-list previews still use `packages/app-ui/services/player.ts`
and do not enter a call.

A cloud voice that fails falls back to the voice of this Mac, and the composer
says so. A person who cannot speak must not meet silence. If the Dialogue voice
breaks after its first sound, the sound stops and the composer says so. The
voice of this Mac does not repeat words that the listener already heard. See
`docs/concepts/streaming-voice.md`.

A voice file is named for what makes its sound:

```
audio/<sha256 of the settings and the words>.mp3
audio/<sha256 of the settings and the words>.wav
```

The MP3 file comes from the text-to-speech endpoint, which exports use. The
WAV file holds the samples of a complete streamed sentence, from the
ElevenLabs voice or the Dialogue voice. Speak plays a kept WAV or MP3 file
without a request.

The settings in the name are the file settings that `fileSettings` in
`src/rules/voice-file.ts` gives: the service, the model, the stability, the
similarity, and the speed. A live Dialogue sentence uses the saved stability
and speed, and ElevenLabs gets a stability mode and no speed. A live Dialogue
sentence plays a kept WAV file or a kept MP3 file with its name.

The words lose the spaces at their ends, and each run of spaces becomes one
space. Case and punctuation stay, because both change how a voice reads a
sentence. The three numbers are written with three decimal places, so `0.5`
and `0.50` give one name.

The same words in the same voice therefore go to the service one time. A
changed voice, a changed number, or a changed word makes a new file. No rule
erases the old files yet.

A message keeps no path to a file. The name is the index, so a message spoken
with an old voice plays with the voice of today.

The Voice tab of the right rail holds Speed, the ElevenLabs model, and
Expression. Expression has three presets, Steady, Natural, and Expressive, and
Custom. A preset keeps the model. Custom shows steadiness and likeness. The
Dialogue voice shows its two models, Eleven v3 and Eleven v3 Conversational,
and the three presets.
It has no Speed, because the Dialogue endpoint has no speed field. The `/voice` screen holds who speaks and
the voices of the account, with a **Try it** button beside the title. Each
change is kept at once, in the `speech` setting. **Try it** speaks one short
sentence, so the user hears a change before a real message. A voice sample
plays from a public address, so it needs no key.

Each writer changes its own fields, over the setting as it stands. The screen
writes `provider` or `voiceId`, and the card writes the model or a slider, so
a change made in one place is not written back over by the other.

The model is asked for twice, on purpose. It sits with the ElevenLabs key, at
`/settings/connections/elevenlabs`, because only a key lists the models. The
card of the rail repeats the question, because a message sounds like the model
as much as the voice, and the card is where the sound is judged. Both write the
same `speech` setting.

The `/voice` screen keeps the work that needs a whole screen: who speaks,
choosing a voice from the account, and cloning one.

### Clone a voice

**Clone your voice** opens the dedicated `/voice/clone` page. A user can
upload one or more audio files, record any of 10 guided samples with the
microphone, or combine both sources. Each file can be at most 25 MB. A name
and one sample are required. The encoded request can be at most 100 MB.

`packages/app-ui/services/cloning.ts` builds the ElevenLabs multipart form.
`providers.cloneVoice` in `src/platform.ts` sends its bytes through raw Tauri
IPC. Rust adds the cached ElevenLabs key and forwards
the form to the fixed `/v1/voices/add` endpoint. Audio does not become JSON or
base64, and the key never reaches the WebView.

After creation, the screen selects the new voice. It selects ElevenLabs, or
keeps Dialogue when Dialogue is in use. It keeps the current speech model and refreshes the account voice list. A stale provider
list cannot hide the new row while ElevenLabs updates the account. The form
keeps its fields and samples after an error, and clears them after success.
Success returns to `/voice`. Leaving the cloning page before success removes
the draft.

### Use the voice in FaceTime

The Talk audio selector can publish `September Microphone` as a macOS audio
input. The input exists only while September runs and the control is on.

1. Open Talk in the panel. Then press the headphones key beside **Speak**.
2. Turn on **September Microphone**.
3. Allow system audio capture when macOS asks.
4. Open FaceTime and select **September Microphone** from the Video menu.
5. Speak a message in September.
6. Turn off **September Microphone** when the call ends.

If callers hear nothing, allow September under System Settings, Privacy &
Security, Audio Recording. macOS publishes no way to read that answer, so a
refused microphone carries sound with no words in it and reports no error.

September removes the input when it quits. The next start also removes a stale
input that remained after an unexpected exit. This feature requires macOS 14.2
or later and does not install an audio driver.

## Release the desktop app

Set these variables in the ignored root `.envrc`:

- `APPLE_TEAM_ID`
- `APPLE_SIGNING_IDENTITY`
- `APPLE_PROVISIONING_PROFILE`, the path of the Developer ID provisioning profile
- `APPLE_API_ISSUER`
- `APPLE_API_KEY`, the ID of the App Store Connect API key
- `APPLE_API_KEY_PATH`, the path of that key file

Run `make desktop-release` from the repository root to create the distribution
DMG. The command loads the Apple credentials from `.envrc`, notarizes and staples the
DMG, checks it with Gatekeeper, and prints its SHA-256 checksum.

The download link on the web home page points to
`releases/download/v<version>/September_<version>_aarch64.dmg`, built in
`apps/web/src/components/home/platform-section.tsx`. The site deploys again
when the version in `package.json` changes. Publish a release in this order:

1. Run `make desktop-release` on an Apple silicon Mac.
2. Tag the commit `v<version>` and push the tag.
3. Create the GitHub release for the tag and upload the DMG.
4. Merge the version change to `main`.

`pnpm tauri:build` signs the app when `APPLE_TEAM_ID` and
`APPLE_SIGNING_IDENTITY` are set. Then it adds `src-tauri/tauri.signed.conf.json`,
which puts the provisioning profile in the bundle. Without them, it builds an
unsigned app.

`package.json` holds the app version. `src-tauri/tauri.conf.json` reads it for
the bundle, and the DMG name uses it. The crate version in `Cargo.toml` does
not go into the bundle.

## Measure saved typing and service use

September records two local signals. Efficiency compares the characters
in spoken messages with the keys pressed in the Talk composer. Service use
counts writing and speech requests in dollars, tokens, characters, and
ElevenLabs credits.

Settings > Usage shows service use, with service and feature breakdowns, recent
requests, the current ElevenLabs credits, and CSV download. The period selector
uses the local calendar day, Monday-to-Sunday week, or calendar month. It
starts on the current month. The desktop app has no Today screen, so it does
not show Efficiency.

Talk counts printable keys, Backspace, and Enter. A phrase, suggestion, undo,
or clear action does not add a key. September records the count only after
SQLite accepts the message, so a failed message write creates no usage event.

AI events record the feature, provider, model, token counts, latency, result,
and what the call cost. Speech events record the voice service, model,
characters, estimated quota credits, cache status, latency, and result. Local
Apple and macOS calls are free. ElevenLabs uses prepaid quota credits. An
OpenRouter model whose published rates September holds records an estimated
cost from those rates and the tokens the call used; a model nobody prices
records none.

Usage events stay in `analytics_events` inside `september.sqlite3`.
`USAGE_RETENTION_MS` in `packages/core/rules/usage-summary.ts` sets how long an
event stays, which is 90 days. Each usage read and each backup export sends the
boundary to Rust, and Rust deletes the older events first. An event exactly at
the boundary remains.
Recording is best-effort and never stops speaking or writing.

`packages/core/rules/usage-summary.ts` holds the key-count, range, aggregation, and CSV rules.
`packages/app-ui/services/usage.ts` records and reads events through the store of the platform.
A failed record goes to the console.
`packages/app-ui/pages/usage.tsx` draws the report.

## Walk through setup

Each step is a route: `/welcome`, `/choose`, `/profile`, `/connect`, and
`/finish`.
Everyone follows the same five steps. Connecting cloud services is optional.
`STEPS` in `packages/core/rules/onboarding.ts` owns the sequence, and the sidebar, the
guards, and both navigation directions all read it. The router uses hash history,
because Tauri serves the built files from the asset protocol. A step opens only
after the answers it needs exist. The answers stay in memory until the
last step writes them to the `setup` setting.

The brand, the setup title, and the step list are in a left indigo sidebar.
Each step opens as an inset white card beside it. All sections on a step stay
open. There are no collapsible groups.

The setup sidebar shows the brand mark. `packages/app-ui/blocks/brand.tsx` reads it from
`packages/app-ui/public/logo.svg`, the file the brand publishes.

The name field starts with the name from the operating system. The user can
change it.

## Connect a service

The `/connect` step asks two questions: which service gives AI Assistance, and
which service speaks. Each question starts with an answer that already works,
so a user on a supported Mac continues without an action.

| Job           | Choices                              |
| ------------- | ------------------------------------ |
| AI Assistance | Apple Intelligence, OpenRouter, none |
| Voice         | macOS system voice, ElevenLabs       |

An API key goes to the macOS Keychain, through Rust. The React code sends a key
one time and reads back a status. No key enters the draft, SQLite, an event, or
the browser storage. Every call to Rust goes through `call` in `src/commands.ts`.

Rust reads both Keychain entries when the app starts and keeps the values in
memory. Provider commands use that cache. Connecting or forgetting a service
updates both the Keychain and the cache, so the change takes effect at once.

AI Assistance is the one job the WebView performs itself, with a typed model
client. It is never given a key. `writing_proxy` answers with the address of a
loopback proxy and a token that lasts one run; the proxy exchanges that token
for the real key and forwards the request. See
[desktop providers](../../docs/concepts/desktop-providers.md).

The voice list comes from `GET /v2/voices`, with `page_size=100`. A page gives
10 voices without `page_size`. The list holds every voice with its category.
The screens show the voices of the account, and the stock ElevenLabs voices
only for a search or for an account with no voices of its own.

Rust gives the list in the order of ElevenLabs, with the category and
`is_owner` of each voice. `voiceRows` in `packages/core/rules/voice.ts` groups
and sorts the rows.

The Voice screen shows the voices in four groups, each in two columns.
**Yours** holds the voices the user made: ElevenLabs sets `is_owner` on a
cloned or designed voice. **Heard lately** holds the last three voices that
the user played, newest first. **From the library** holds the voices the user
added from the ElevenLabs library, such as a professional voice with
`is_owner: false`. **ElevenLabs voices** holds the `premade` voices. Each group
other than Heard lately is sorted by name.
`voiceRows` in `packages/core/rules/voice.ts` makes the groups. It also moves the
description in a name such as "Roger - Laid-Back" to a second line. A voice
played now joins Heard lately on the next visit, so a row does not move while
the user scans the list. The `heard-voices` setting keeps the list on this
device, and a backup leaves it out.

The ElevenLabs voice list carries a public sample for each voice. The preview
button plays that sample, so it needs no key and no speech call.

The screens read a voice and a model by `id`. ElevenLabs names them `voice_id`
and `model_id`, so Rust renames each one on the way in only. A two-way rename
gives the screen no `id`, and every row then looks selected.

## Change a setting

`/settings` holds the answers that setup collected. It is a layout with a
section list beside the open section, ported from the web app.

| Section       | Route               | Holds                                                   |
| ------------- | ------------------- | ------------------------------------------------------- |
| Services      | `/settings`         | The state of each service, its key, and its model       |
| Access        | `/settings/access`  | How you choose things, the text size, and the theme     |
| AI Assistance | `/settings/writing` | Who writes, and what the model knows about you          |
| Usage         | `/settings/usage`   | Service use, quota, recent calls, and CSV               |
| Panel         | `/settings/panel`   | Float on top, and the state of the global key           |
| Data          | `/settings/data`    | A portable backup download and restore, and Copy notes to September Keyboard |

Listening still needs a transcription backend, and Account needs an account.
The service and the voices keep their own screen, `/voice`, in both apps. The
model and the sound moved to the rail of a space.

`packages/core/rules/navigation.ts` holds the rules that a test can read: the sections, the
open section, and the guide for each cloud service. `packages/app-ui/layouts/settings.tsx`
holds the section list, and the `packages/app-ui/pages/settings*.tsx` files hold the screens.

The Data section saves the portable settings and every domain row as one JSON
file in the Downloads folder. It does not include Keychain keys, the selected audio output, cached
audio paths, or internal state. Version 2 includes the separate Agent
transcripts. Import also accepts version 1 with no Agent messages, validates
the complete file, previews its counts, and replaces the portable SQLite rows
in one transaction. A file from the browser app uses the same format.

Import accepts the older `writingService` and `writingModel` fields and converts
them to `defaultModel`. It preserves the setup owner ID so restored rows remain
visible after reload.

The Data screen shows a brief activity log during backup and import. It reports
progress, skipped-entry counts, and errors. Each attempt starts a new log.
A successful import reloads the app and clears the log.

Older setup values can have no owner ID. Export uses the current Mac login
name in the backup and keeps the stored setup value unchanged.

Older panel settings can name the retired Camera tab. Export and import change
this tab to Phrases. Other unsupported panel tabs remain invalid.

A press on **Set up** opens `/settings/connections/openrouter` or
`/settings/connections/elevenlabs`. The page gives the steps, takes the key,
and opens the address of the service in the browser of the Mac. The key goes
straight to the Keychain, through `providers.connect` in `src/platform.ts`.

The key pages hold no model list. The OpenRouter page links to AI Assistance,
where the user chooses the models.

AI Assistance shows the provider first: Apple Intelligence, OpenRouter, or No
AI Assistance. The Suggestions section has a switch and a model list. The Agent
and phrases section has two switches and one model list. Each list is a
`PickList` with a fixed height. See [One list picks one row](#one-list-picks-one-row).

`packages/core/rules/model-config.ts` holds the two curated lists,
`SUGGESTIONS_MODELS` and `AGENT_MODELS`. Each list starts with **Automatic**.
A Frontier group and an Open models group follow. A saved model that is not on
a list shows as the first row, "Current: <id>".

**Automatic** is the first row, and the default. Suggestions and phrases send
the `FREE_MODELS` list, and OpenRouter uses the first free model that answers.
The agent sends `openrouter/free`.
The agent and phrases model goes into `setup.defaultModel`. The suggestions
model goes into `setup.suggestionsModel`. If `suggestionsModel` is null,
Suggestions use `defaultModel`. A provider change writes the new service into
both values. `packages/app-ui/services/ai.ts` sends the model with each request.

AI Assistance settings have independent switches for automatic suggestions,
phrase generation, and the agent. All three default to on. If the agent is off,
the space mode control hides Agent, and a new or saved space opens in Talk. AI suggestions wait for whitespace or
`. , ! ? ; :` after an edit. Local word completion stays immediate.
SQLite settings and portable backups preserve all three switches. Failed settings
writes report an error and keep the saved value.

The default writing selection powers the Agent. The desktop backend forwards a
fixed tool-calling request to OpenRouter, or to the bundled apfel sidecar
through the `appleUrl` of the proxy. The
Automatic choice uses OpenRouter's `openrouter/free` router, which selects a
current free model that supports the request's tools. The core runtime applies read
tools and changes automatically, and stops only on a delete, until the user
approves or rejects it. Agent changes to Talk rows never speak those rows.

`packages/app-ui/blocks/services.tsx` holds the parts that setup and settings share: the
mode card, the mark of each service, the state pill, and the key panel. A brand
asset is therefore named one time.

### One list picks one row

`PickList` in `packages/app-ui/blocks/pick-list.tsx` picks one row of many. The model
lists and the voice list use it. A row with a `group` starts a heading. A caller
sends `fixedHeight` to scroll the rows inside one box height, as the model lists
of AI Assistance do.

A dropdown is not a control for a dwell. It opens on a press, and it closes
when the pointer rests somewhere else. `PickList` stays on the screen: two
columns of 44px rows, as `DESIGN.md` asks, and the row in use has the primary
border. A caller with no room for two columns sends `columns={1}`, as the
320px card of the rail does.

A search field appears above the rows when the list holds more than eight.
Each word of the query must be in the name, through `matchesWords` in
`packages/core/rules/pick.ts`. A caller with another rule sends `filter`. A caller with a control for each row sends `after`,
and the voice list sends the play button. Each row shows a radio mark, the
name, and a detail line when the row has one. The rows of each group fill the
columns under the group heading.

Every change is kept at once, as the Voice card of the rail does. There is no
Save button to forget. A text field saves on each edit, and the writes run one
at a time, in order.

The setup steps ask how September runs. Settings does not ask again, because
one answer in two places lets the two disagree.

The speaking style and the personal words go to the writing service as its
user context. `userContext()` in `packages/app-ui/services/ai.ts` assembles them.

Buttons, inputs, and labels come from shadcn/ui. The primitives are in
`packages/ui/components/`. Run shadcn from that package to add one more:

```sh
pnpm --dir ../../packages/ui dlx shadcn@latest add <name>
```

## Run the app

Install Node.js 20 or later, pnpm, Rust, and the Tauri system dependencies.
Then run:

```sh
pnpm install
pnpm tauri:dev
```

The UI dev server uses `http://localhost:3010`. The panel first opens at
834×1194, the 11-inch iPad portrait size. Later launches restore its size and
position from the last exit.

The app runs on macOS 14.2 or later. That floor comes from the Core Audio
process tap behind September Microphone, the newest system call the app makes.
Apple Intelligence is the one feature that asks for more, and it reports itself
unavailable on a Mac that cannot run it.

Local text generation requires these items:

- An Apple Silicon Mac
- macOS 26 or later
- Apple Intelligence enabled

The backend starts apfel when a screen first asks for its status or generation.
It reuses a healthy process and replaces one that stops responding, so apfel
does not delay an app start that never needs local AI Assistance.

`pnpm tauri:dev` downloads the pinned apfel v1.12.0 binary on the first run.
The command makes sure that both archive and binary checksums match.
`pnpm tauri:build` does the same work before it builds the app bundle.

Run this command to prepare the binary without starting Tauri:

```sh
pnpm apfel:prepare
```

On unsupported systems, September starts without the sidecar. The Rust status
command reports that the local provider is unsupported.

## Try the eye tracker

Select **Eye tracker** in the More menu of the panel header. Press **Start camera** to see one camera
box zoomed around your face. When September finds both eyes, press
**Calibrate**. Look at each of the four dots until it moves to the next corner.
Press **Cancel calibration**, or Escape, to stop the calibration.
The indigo pointer appears after calibration. It is clipped to the box, cannot
press controls, and does not appear on any other page.

AVFoundation and Apple Vision run through Rust. The WebView receives a
320-pixel in-memory face crop, a smoothed eye-relative point, and tracker
status only while the test bed runs. Four calibration samples map that point to
the box. September saves none of them. Press **Stop camera**, or leave the
page, to stop capture and clear calibration.

## Check the UI

```sh
pnpm test
pnpm build
```

`pnpm test` runs the Vitest tests, then the Rust unit tests with
`cargo test --lib`. The Vitest tests cover the eye-tracker calibration, the
Panel section of Settings, and the command contract. The Rust contract tests
in `src-tauri/src/rpc/contract.rs` read the same examples. The shared routes,
screens, and rules have their tests in `apps/web`, `packages/app-ui`,
`packages/ui`, and `packages/core`. Rust tests cover native services,
persistence, providers, and process boundaries.

Run the Rust checks from `src-tauri/`:

```sh
cargo test
cargo clippy --all-targets --all-features -- -D warnings
cargo fmt --all -- --check
```

The Rust backend stores settings, spaces, Talk messages, Agent messages, notes,
and phrases in SQLite. It provides typed commands for each domain row. See
[`src-tauri/README.md`](src-tauri/README.md) for the complete storage and RPC
contracts.

## Speech and unfinished words

Stop invalidates pending speech as well as stopping playback. A cancelled
cloud result cannot play or trigger system fallback. An already submitted
provider request can still complete and incur charges. Speech failures show a
retry message. Present pauses on an unsuccessful chunk instead of advancing.

Talk saves unfinished words per space in local settings (`talk-draft:<id>`).
These drafts are device-local and are not included in portable backups.
A successful message save clears only the draft that was sent; later edits
remain. Pending or failed saves show their state and offer retry on failure.

Note text and titles start saving on each edit. Writes through the note-update
hook run in order within a space. The close button of the panel hides the
panel, so pending edits continue to save.
A forced quit, crash, or power loss before a write finishes can still lose it.

The Welcome screen includes a Terms & privacy summary before personal details
or service connections. It summarizes local storage, optional providers, and
the MIT terms. Full policies open in the browser while setup stays in place.
Get started advances to How you choose. It does not record consent to optional processing.

OpenRouter connects through browser authorization in setup and Settings. Rust
uses PKCE and a temporary loopback callback on a free port. It exchanges and
checks the key before saving it to Keychain; the WebView receives only status.
Cancel closes the attempt, and an unanswered attempt expires after five minutes.

Help screenshots live in `packages/app-ui/public/help/`, and both apps serve
them through `appConfig` in `vite.shared.ts`. Browser captures
use the 1376 × 1032 iPad landscape viewport at 2× pixel density. Captions
identify the browser UI. The shared guides place close-ups beside steps and
open screenshots in a keyboard-accessible dialog. The catalog records capture
widths to keep small details readable without stretching them.
