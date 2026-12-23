# Keyboard for macOS

A floating accessible keyboard that types into whatever app is in front, with
shortcut panels around it. It predicts sentences and words, speaks text
aloud, and has a Talk mode and a Write paper. Built with SwiftUI + AppKit, no
dependencies.

```
Sources/
  SeptemberKit/     models, design tokens, views: everything testable
    Accessibility/  AXNode and AXTree (a snapshot of the tree of another app), AccessibilityPermission
    Clipboard/      the clipboard history and the watcher of the clipboard
    Design/         tokens, metrics, typography, rainbow and mono styles
    Keyboard/       key definitions, the K2 layout, KeyboardController, PressTracker
    Input/          modifiers, keystrokes, layout-aware key code map
    Integration/    the session that joins the parts, the assembly that builds it, panel placement, the app in front, the import of old JSON files
    Panels/         panel model, JSON loading, the grid of Mine and the Write panels, the shortcut suggestions
    Predictions/    sentence predictions and word completions
    ScreenContext/  the text near the focused field, and the rule of each app
    Speech/         the voice and sound output: macOS voices, Personal Voice, ElevenLabs, Core Audio outputs
    Storage/        the keyboard database (keyboard.sqlite), the sentence history, and the text log
    Talk/           Talk mode, the Said list, the Phrases panel
    UserPanel/      My Panel, its use counts, private text, the Accessibility Keyboard import
    Settings/       the pages of the Settings window
    Write/          the documents of Write, `WriteController`, and the plain text of a card
    WriteEditor/    the native Markdown editor of Write, the Write paper and its header, the 4:5 share images, and the desk
    Views/          keys, shortcut buttons, panels, the keyboard screen, the views of each part
    Resources/      Panels/{text,system,rectangle,phrases,write,write-documents}.json,
                    Context/<bundle id>.json
  Keyboard/         the app: floating panels, CGEvent sink, focus watcher, modifier tap, other input monitor, tree reader,
                    menu bar, the shared accessibility reads (AXFocus), the Settings window
  WriteLab/         the Write paper on its own, with a stand-in for the keyboard bar
Tests/KitTests/     tests (see "Tests" below)
```

## Commands

```sh
make run        # run unbundled in the foreground
make dev        # same, detached
make stop       # quit a running Keyboard
make test       # run the test suite
make app        # build and sign September Keyboard.app
make dmg        # package the app in an installable DMG
make release    # sign with Developer ID, notarize, staple, and check the app and the DMG
make publish    # upload the DMG of make release to a GitHub Release
make open       # build, sign and launch
make snapshots  # render the keyboard and component library to .build/snapshots
make lab        # run Write Lab, the Write paper on its own
make landing-media  # render the screenshots and animations of the keyboard page of the web app
```

`make run` and `make dev` show the keyboard on your screen. When you are done,
run `make stop`.

Run them from `apps/keyboard/`. From the repo root, use `make mac-run`,
`mac-dev`, `mac-stop`, `mac-test`, `mac-app`, `keyboard-dmg`, or
`keyboard-release`.

`make run` and `make dev` launch Keyboard as a child of your shell, so it
inherits the terminal's Accessibility permission — keys type into other apps
with nothing to grant. The signed bundle from `make app` is a separate identity
and needs its own grant (below).

The app is September Keyboard, with the bundle identifier
`app.september.keyboard`. The version is `CFBundleShortVersionString` in
`Resources/Info.plist`.

The icon is a keyboard in the frame of the September mark
(`packages/app-ui/public/logo.svg`), so that it differs from the icon of the
desktop app. Its source is `Resources/AppIcon.svg`. After you change the SVG,
run `make icon` to make `Resources/AppIcon.icns`. The command needs
`rsvg-convert` (`brew install librsvg`).

## Build the DMG

Run `make dmg` to build the signed app and create
`.build/release/September-Keyboard-<version>.dmg`. The disk image contains
`September Keyboard.app` and an `Applications` shortcut.

The build uses the `Keyboard Dev` signing identity when it is available. If
the identity is missing, the app is signed ad hoc for local installation and
macOS resets its Accessibility permission after the next build.

## Release

A release is a DMG that anyone can open. The app and the DMG are signed with
a Developer ID, notarized by Apple, and stapled. Each one has its own ticket,
so the app opens without a network connection after the user copies it out of
the DMG.

`make release` reads the credentials of the desktop release from the `.envrc`
file in the repository root: `APPLE_SIGNING_IDENTITY`, `APPLE_API_KEY`,
`APPLE_API_ISSUER`, and `APPLE_API_KEY_PATH`. The file is not in git.

1. Set the new version in `CFBundleShortVersionString`, and increase
   `CFBundleVersion`, in `Resources/Info.plist`.
2. Add a `## <version>` section to `CHANGELOG.md`.
3. Run `make release`. In a worktree, which has no `.envrc`, run
   `make release ENVRC=<path to .envrc>`.
4. Open the DMG on a second Mac, or in a new user account, and do the checks in
   "Check a release" below.
5. Run `make publish`. It creates the GitHub Release `keyboard-v<version>` on
   `sonnes/september` with the DMG and the notes of `CHANGELOG.md`. A 0.x
   version is a pre-release, as the desktop releases are.

Notarization takes from 2 to 15 minutes for each of the two uploads. If Apple
rejects an upload, `make release` stops. Then run
`xcrun notarytool log <submission id>` with the same key to read the reason.

### Check a release

- Gatekeeper opens the app with no warning.
- The first launch shows the Accessibility banner. After you allow September
  Keyboard in System Settings, the keys type into another app.
- Settings opens, and Speak in Talk mode reads the Talk bar aloud.
- The Write paper opens and saves a document.

## The windows

The keyboard window holds the sentence predictions, the input bar, and the
keys. A row of word completions sits on top of the keys. Cut, Copy, Paste, and
History are at the left of the input bar. Type, Talk, Write, and Settings
are at the right of the input bar. In Talk mode, Speak is before them. In
Type mode, Arrange is between Write and Settings. The input bar is as wide as the keys and sits over them.
The input bar shows one line: the line of the field that holds the caret. A
field of many lines, such as a Markdown editor or a contenteditable field,
shows only that line. The predictions still read the whole text.
The clipboard buttons sit past the left edge of the keys, so the keyboard
window has a clear space at the left of the keys.

The word row merges personal next-word and context-scored prefix completions
from `PersonalLanguageModel` with the candidates of macOS, the words and the
emoji of the QuickType bar. The keyboard sends the paragraph of the caret and
the language of the keyboard layout, as the Apple Accessibility Keyboard does.
In a word, a candidate that starts with the typed letters completes the word,
preserving user casing for words with non-initial capitals. Another word is a
correction, with an accent border, and an emoji replaces the word. A press on
a correction or an emoji deletes the typed word first. At the start of the
text, after a space, or after a mark, the candidates give the next word. After
a mark with no space, a press types a space before the word.

The keyboard asks for up to 20 words. Each button is as wide as its word, and
the row shows the words that fit, best first. A word that does not fit is left
out, and a shorter word after it can take its place. A full row shares the
space at its end among the buttons. `WordRowFit` holds the rule.

When you press Return, or Speak in Talk mode, the keyboard tells macOS which
picked words the text still holds. macOS learns from these responses. Private
text and password fields send nothing.

The sentence predictions show only after you type. When the focus comes to a
field, the stack stays empty until the text of the field changes. The text
before the caret must also hold a letter. An empty Talk bar shows no
sentence predictions. The word row does not wait.

Apple Intelligence gets a request only at the end of a word: when the text
before the caret ends with a space, a mark, or a new line. The request waits
300 ms after the last change, for a paste or a fast burst of keys. Inside a
word, the history rows change at each letter, and a row of the model stays
while it still continues the typed text. The model never gets a partial word.

The stack has two columns of up to three rows. The left column holds the
sentences of the history, best score first, with a green fill and the icon ↺.
They show at once. The right column holds the rows of Apple Intelligence,
with an indigo fill and the icon ✦. A row never goes to the other column. The
spoken label of a tile starts with "Said before" or "Suggested", so the
source does not depend on colour only. A model row with the words of a
history row does not show. A row that shows keeps its place while it still
continues the typed text, so a row does not move under a dwell or a switch.
A new row fills only an empty place. When the user clears the sentence
history or turns it off, the history rows go at once. A row shows the most tiles that fit in
its column. When Apple Intelligence is not ready, the history rows still
show, and its notice shows only when no row matches.

When you press Return on the keys, or Speak in Talk mode, the keyboard splits
the whole field, or the Talk bar, at each new line and then into sentences.
Each sentence goes into the history and its per-app or `talk` context table
in `~/Library/Application Support/September Keyboard/keyboard.sqlite`, and
updates `PersonalLanguageModel` in memory. Only the user can read the file
and its `-wal` and `-shm` files. A sentence that you send again gets one more
use, but only one use for each field: Return pressed again in the same email
does not count its sentences again. A focus move or an empty field starts the
count again. Case, curly quotes, end marks, and extra spaces do not make a new
sentence. While you type, the history column cascades whole-sentence prefix
matches (14-day half-life) into mid-sentence suffix continuations and
confidence-gated 5-gram beam phrases from `PersonalLanguageModel` (30-day
half-life), and Type mode retrieves relevant historic sentences from that app
for Apple Intelligence. The history keeps 10,000 sentences at most, and
removes the sentences that you used least recently. It keeps nothing from a
password field, from private text, or from the Write window. Return on the
hardware keyboard does not add to the history. The Predictions page of
Settings turns the history off and clears it. When the history is off, it
keeps no sentences and wipes the personal model. If the database does not
open, the keyboard moves it to `keyboard.broken.sqlite` and starts an empty
database.

The Phrases panel, the Text and System keypads, and My Panel
float in windows of their own. A press on a phrase in Type mode speaks the
phrase, and the text of the field does not change. The panel never takes the
focus. By default they sit beside the keys. To move the keyboard window or a
panel, drag it by the grip at its top. A drag does not take focus from the app
in front. The keyboard keeps the place of each window for the next launch. If
a saved place is on no screen, the window goes back to its default place. The
keyboard window and the panels never take focus. The panels show only in Type
mode. `DetachedPanel.isShown(in:)` holds the rule.

Arrange moves the panels back beside the keys, at the place where the keyboard
is now. The menu bar item has the same command, Arrange Panels. System,
My Panel, and Phrases go to the left of the keys, with System nearest the keys
and Phrases at the far left. Text goes to the right. If a panel does not fit on
its side, it goes to the other side. Each panel stays on the screen.
`PanelPlacement.arrangedFrames` holds the rule.

The Text keypad holds the word, line, and selection moves, in two columns,
and a last row of three window buttons.
The arrow keys, Page Up, and Page Down are keys of the keyboard, so the Text
keypad does not have them.

The System keypad has three columns. It holds Undo, Redo, Select All, Save,
New, Open, Print, and Close, and then Find, Mission Control, Scroll Up,
Scroll Down, the zoom keys, Full Screen, and Quit. These shortcuts are the
same in each app, so System is the one place for them. No keypad and no Write
panel repeats a key of the keyboard, a button of another keypad, or Cut, Copy,
or Paste.

Scroll Up and Scroll Down scroll the place where the pointer last rested
outside the keyboard, as the scroll menu of Dwell of macOS does. The pointer
rests when it stays still for 0.4 seconds, or where the user clicks.
`PointerRestTracker` finds that place from the global monitors of
`OtherInputMonitor`. A held scroll button repeats at the key repeat rate of
macOS. Each step is 40 pixels. `CGEventSink` posts the scroll to the app of
the window at that place, because the pointer is on the keyboard. The
scroll has no modifier flags, so a latched Shift does not turn it sideways.
The Shift stays latched for the next key. A scroll works in Talk mode too.
If the pointer has rested nowhere yet, the keyboard
beeps. In panel JSON, a scroll button is
`{"type": "scroll", "direction": "down"}`. The directions are `up`, `down`,
`left`, and `right`.

The last row of the Text keypad places the focused window of the app in front
through Accessibility, as [Rectangle](https://rectangleapp.com) does. It needs
no window manager. The row has Left Half, Center, and Right Half. A half
puts the window on that side at 1/2 of the work area and its full height.
When the user presses the same half again and the window still has the frame
of the last press, the width cycles through 1/2, 2/3, and 1/3. A window that
the user moved or resized starts again at 1/2. Center keeps the size of the
window and centres it. A window that keeps its own size goes to the edge of
its side. The work area is the visible frame of the screen that holds most of
the window, above the top of the input bar and the shortcut panels on that
screen, so a placed window never goes under the keyboard. The sentence
predictions above the input bar do not count. When the desk or a Write
paper is in front, the row moves that window: the paper with the focus. With no focused
window, the keyboard beeps. A window button works in Talk mode too, and a
latched modifier stays for the next key. `WindowPlacement` holds the rules,
and `AXWindowMover` reads and moves the window. Each button shows an icon in
place of its keys: a small screen with the part of the window filled. In panel
JSON, a window button is `{"type": "window", "place": "left-half"}`. The
places are `left-half`, `right-half`, and `center`.

My Panel shows Mine: the buttons that the user made on the My Panel page of
Settings. While Write is in front, My Panel has a second tab with the Write
keys. The title of a keypad is as tall as the tabs of My Panel, so the buttons
of all the panels start at the same height. System, Text, and My Panel end at
the same height.

The buttons of My Panel are in the `user_button` table of
`~/Library/Application Support/September Keyboard/keyboard.sqlite`. The text
of a private text button is in the Keychain, not in the table. The switch
"Make new text private" is in `UserDefaults`.

My Panel ranks its buttons by their presses. A press loses half its weight in
14 days. The presses are in the `button_use` table of
`~/Library/Application Support/September Keyboard/keyboard.sqlite`. The table
holds button IDs, not text.

In Talk mode, the keys type into the input bar of the keyboard, and other apps
get no keys. The shortcut panels hide. Phrases show at the left of the keys,
and the Said list shows at the right. Speak reads the bar aloud and adds it to
the Said list.

Talk mode keeps its own history, the Said list, in the `talk_line` table of
`~/Library/Application Support/September Keyboard/keyboard.sqlite`. No other
part of the keyboard uses this table. The history keeps each line for 30
days, and 1,000 lines at most. The sentence predictions of Talk mode use the
lines of the last hour. Type mode does not use the history. To clear it, open
Settings, then Speech, then click Clear Talk History.

Cut, Copy, and Paste press Command-X, Command-C, and Command-V in the app in
front. In Talk mode they act on the Talk bar: Copy copies its text, Cut also
clears it, and Paste types the clipboard into it. Cut and Copy are off when
the field shows no selection, and in a password field. If the app shows no
field, Cut and Copy stay on. Paste is off when the clipboard holds no text.

History shows the text that you copied, in the place of the sentence
predictions. A page shows six texts. The newest text is at the bottom left,
next to the input bar. A press on a text pastes it into the app in front, or
types it into the Talk bar in Talk mode. Then the predictions show again.

The clipboard history is in the `clip` table of
`~/Library/Application Support/September Keyboard/keyboard.sqlite`, and only
the user can read the file. The history keeps each text for 7 days, and 200
texts at most. A copy of a text that is already in the history moves it to
the newest place. The history keeps no copy from a password manager, no copy
of a file, and no copy from a password field or a field with private text.
The Clipboard page of Settings turns the history off and clears it. When the
history is off, it keeps no texts.

At the first launch after an update, the keyboard moves the lines of
`talk-history.json`, the texts of `clipboard-history.json`, the presses of
`my-panel-usage.json`, and the buttons of `my-panel.json` into the database.
Then it removes the files. If a file does not decode, the keyboard moves it to
`<name>.broken.json`, and the database gets no rows from it.
At launch, the keyboard also removes `usage.json` and `learned.json`. No part
of the keyboard reads these files.

Write opens the desk of documents. It does not create a document. If papers
are open, Write brings each of them to the front, with the active paper in
front. Return on a card opens the document on a Write paper: a sheet with round corners, no window frame, and a native
Markdown editor in the manner of iA Writer. The paper comes out of the input
bar and opens above the keyboard. It is as wide as the largest A4 page above
the keyboard, and as tall as its text. The paper grows up by one line at a
time as the user types. At the top of the page it stops, and the editor
scrolls its text. If Reduce Motion is on, nothing animates. `WritePaper`
holds the rule.

The papers move on the snappy curve, `cubic-bezier(0.2, 0, 0, 1)`. The first
paper rises out of the input bar in 0.26 seconds. A next paper rises 20
points into its place of the cascade in 0.24 seconds. A paper that takes the
focus settles up 10 points into place in 0.18 seconds, and its page does not
move. A closed paper drops 14 points and fades in 0.16 seconds, and the next
paper has the focus at once. The papers turn into the cards of the desk in
0.28 seconds. The timer of a motion runs only while a paper on the screen
moves, so an idle paper uses no CPU.

More than one paper can be open. Each open document has its own paper, with
its own editor, undo history, and delayed save. A new paper takes the first
free place of a cascade of 6 places: each next place is 28 points to the
right and 24 points up from the place before it, or to the left at the right
edge of the screen. A closed paper frees its place. A document never opens
on two papers: a second open brings its paper to the front. A drag in the top
28 points of a paper moves it, also while its text is scrolled, and the
window buttons of the Text keypad place it. A moved paper keeps its place and grows up from there.
A drag of the 5-point rim along the edges of a paper resizes it, and each
corner takes 14 points along its two edges. A paper is at least 320 by 140
points. A side edge changes only the width: the text wraps again, and the
paper still grows with its text. A top or bottom edge, a corner, or a window
button that changes the height pins the height. The paper then keeps that
size when you type, switch papers, or go to the desk and back, and the text
scrolls inside it. A paper that opens on a new page is not pinned.
Command-\` goes to the next open paper, and Shift-Command-\` to the
previous one. Next Paper on the Write panel does the same. A click on a paper
makes it the active paper, and the input bar shows its caret. The other
papers rest: their text and header are at 76% opacity, and their sheet
stays opaque, so papers that overlap never show through each other. Close
closes its paper, and when that paper is active, the last other paper takes
the focus.

The editor is `WriteEditor`: an `NSTextView` on TextKit 1, with no web view
and no package. The text of the view is the plain Markdown of the document,
so every `.md` file opens and saves byte for byte. There is no source mode.
`WriteStyler` styles each paragraph as the user types: a New York serif body,
SF Pro headings, and SF Mono for code, fences, and pipe tables. An edit
styles only its own paragraph, and the lines below it only when a fence
opens or closes. The marks of a line, such as `# `, `- `, `- [ ] `, and
`> `, hang in the gutter at the left of the prose in a muted colour, so the
prose of every block starts on one edge. The marks of bold, italic, code, and
links stay in the text in the muted colour. `WriteLayoutManager` draws the
code boxes, the pills of inline code, the quote bars, the rules, and the
checkboxes. A click on a checkbox checks or unchecks its task, and Undo
takes it back. The sizes, the colours, and the fonts are in
`Metrics.WriteEditor`, `Tokens`, and `Typography`.

The caret is a round bar in the accent colour. After a key press it glides
to its next place. After a click, or with Reduce Motion on, it jumps. It
stays solid for 0.5 seconds after a change, then blinks. While the paper is
not the key window or the text does not have the focus, the caret has no
animation.

Keyboard has no Edit menu, so the editor answers its shortcuts itself:

| Keys | Does |
|---|---|
| Command-X, C, V, A | Cut, Copy, Paste, Select All |
| Command-Z, Shift-Command-Z | Undo, Redo |
| Command-B, I, E, Shift-Command-X | Bold, Italic, Code, Strikethrough of the selection, or a pair at the caret |
| Command-K | Link the selection, with a web address of the clipboard |
| Command-Option-1 to 6 | Heading level of the line, or no heading |
| Command-D | Focus mode: the text outside the sentence at the caret is dim |
| Command-F | Find |
| Command-Return, Command-click | Open the link at the caret |

Return on a list item, a task, or a quote starts the next line with the same
mark and the next number. Return on a mark with no text clears the mark.
`[ ] ` at the start of a line becomes `- [ ] `. Tab and Shift-Tab move a list
item in and out by two spaces, and Tab types two spaces in code.
`WriteRules` holds the rules. Focus mode and the matches of Find are
temporary attributes of the layout manager, so they never change the text or
the undo history.

`[[` shows a list of up to 6 document titles near the caret. Up and Down
move the selection, Return or Tab completes the link, and Esc hides the list
until the caret leaves the link. A click or `AXPress` on a title completes
the link, and the text keeps the focus.

Find is one row at the top right of the paper, in the paper window, so the
paper stays the key window. It lights each match and counts them. Return
goes to the next match, Shift-Return to the one before, and Esc or Close
selects the match and gives the focus back to the text. While the Find field
has the focus, the input bar shows the query.

The input bar shows the line at the caret without its mark, so `# Plans`
shows `Plans`, and Typing Aids capitalize the first word after `# ` or
`- [ ] `. A picked word completion replaces the typed word on the paper, or in
the Find field, in one edit, with no Delete key.

`WriteModel` saves each open document 0.12 seconds after its last edit, so
Write has no Save command. A document that the user opens and does not edit
is not saved.
Command-N starts a new document on a new paper. A `[[` link opens the
document with that title on its own paper, and the paper of the link stays
open. If a save fails, the error shows at the top of the paper. While the
desk is open, the error shows in the notice of the desk, in place of Undo.
If the desk cannot read the file of a card, the notice shows that error.

Each paper has a header in the 48 point margin at its top
(`WritePaperHeader`). At the right are New, Documents, Share, and Close: quiet
symbols in the ink of the paper, each a round button of 28 points that acts
when the button goes up and on `AXPress`. At the left, with more than one
paper open, a pill shows the place of the paper, such as `1 / 2`. A press on
the pill goes to the next paper. A save error shows between the pill and the
tools. A resting paper keeps only Close and the pill. The header hides while
Find is open, and its empty space drags the paper. Close closes the paper and
saves the document.

Share saves the document and draws it as 4:5 PNG images of 1080 by 1350
pixels (`WriteShareImages`), the shape that chat apps show in full. A card
has the paper colour of the current appearance, the margins of the paper, and
the styles of the editor. A long document goes on more than one card, each
with its page number, and a page never cuts a line. The share panel
(`WriteSharePanel`) opens below Share with a thumbnail of the first card,
then each destination:

| Destination | Does |
|---|---|
| WhatsApp, Telegram, Signal | Shows when the app is installed. Puts the cards on the clipboard and opens their files with the app. |
| Messages, Mail, AirDrop | Sends the files with the sharing service of macOS. |
| Copy Image | Puts each card on the clipboard as a PNG and as its file, with no text, so the clipboard history keeps nothing. |
| Show in Finder | Shows the files in Finder. |
| More… | Opens the share picker of macOS, for Photos, Notes, and each Share extension. |

WhatsApp and Telegram for macOS have no Share extension, so the share picker
of macOS does not list them. The panel never takes the focus: Up and Down on
the paper move the highlight, Return picks a row, and Esc closes the panel. A
click or `AXPress` on a row picks it. A click on the text, Find, another
paper, the desk, or a close of the paper closes the panel.
`WriteShareEnvironment` holds the apps, the services, and the clipboard, so
the tests use stand-ins. `WriteLab --export-images <folder> [--file <md>]
[--dark]` writes the cards of a document.

A paste of HTML or RTF becomes Markdown: headings, bold, italic, code,
lists, and links. A paste of a web address over a selection links the
selection. `WritePaste` holds the rule.

Command-O, or the Documents key of the Write panel, turns the papers into the
desk. The open documents save, each paper shrinks into its card, and the
other documents rise out of the bar as paper cards, newest first. The first
card is always New Document. The Find field takes the typing, and the input
bar shows the query. The left and the right arrows move between the cards.
Return opens the selected card on a new paper, or brings its open paper to
the front, and the other open papers come back. Esc goes back to the papers.
If Write opened the desk, Esc closes the desk. Move to Trash of an open
document closes its paper.

While the desk is open, the Write tab of My Panel shows the Documents keys. Rename opens
the document with its heading selected, because the heading is the file
name. Duplicate makes a copy with the name "Title 2". Move to Trash puts the
file in the Trash of macOS, and Undo shows for 8 seconds. Show in Finder
shows the file in `~/Documents/September`. Each card is a button, and its
spoken label is the title, the date, and the first line. The lines of a card
have no Markdown marks. `MarkdownText` holds the rule.

### Present

Present turns the active paper into slides in the manner of iA Presenter, and
speaks them with the voice of the keyboard. Press Present in the header of
the paper, Shift-Command-Return, or the Present key of the Write panel.

The note is the script:

- A rule (`---`) starts a slide. With no rule, each `#` and `##` heading starts
  a slide. With neither, the note is one slide.
- Headings, lists, quotes, tables, and code show on the slide.
- A flush-left paragraph is the voiceover. Each paragraph is a beat, and the
  audience never sees it.
- A line that starts with `//` is a note to yourself. Present skips it.
- An audio tag such as `[warmly]` or `[chuckles]` directs Eleven v3, and
  `[pause 1s]` waits. Other voices skip the tags. `AudioTags` holds the rules.

On the paper, an audio tag shows as a pill, a pause as a teal pill, and a
`//` line in muted italic. `[` at the start of a word lists the tags of
`AudioTagCatalog`, and Backspace after a tag deletes the whole tag. With a
rule or a tag in the note, a small voice mark sits in the margin of each
spoken paragraph. A click on it, or Option-Return in the paragraph, speaks
that beat, and a second press stops it. The Write panel has Voice Tag (`[`),
Slide Break (`---`), and Present.

Present opens one borderless window above the keyboard: a 16:9 slide, and
below it a bar of controls that always shows. The papers hide and stay open.
The bar never covers the slide. On its left are the place (`1 / 3`) and the
cached audio (a press prepares the audio of every beat). In its middle are
Previous, Play or Pause, Next, and Replay. On its right are Subtitles, Pace
(Step or Auto), and Close. A drag on the slide or on the empty bar moves the
window, and a drag of its edges resizes it.
Control-Command-F makes it full screen, so it can go to a projector or a
shared screen in a call.

While Present runs, the Write tab of My Panel shows the Present keys, and the
input bar shows the beat that speaks, with no tags, and the spoken word
selected. The Write button of the keyboard brings the slide window back to
the front, and the papers stay hidden until Present ends. The keys of the
window:

| Key | Action |
|---|---|
| Space, Command-Return | Play or Pause |
| Right, Command-] | Next beat |
| Left, Command-[ | Previous beat |
| Down, Command-Down | Next slide |
| Up, Command-Up | Previous slide |
| Home, End | First or last slide |
| R, Command-R | Replay the beat |
| S, Shift-Command-S | Subtitles |
| P, Shift-Command-P | Pace: Auto or Step |
| Shift-Command-A | Prepare the audio |
| Control-Command-F | Full screen |
| Esc, Command-W, Command-., Shift-Command-Return | Back to the paper |

Present opens paused on the first slide, and makes no narration until you
press Play. Step pace is the default: Play speaks the beats of the slide,
and at the end of the slide Play shows again. Next, Previous, and the other
moves stop the speech and stay paused, so a move never makes narration.
Auto pace goes on to the next slide after the last beat, and a move while it
plays goes on playing from there. Replay speaks the beat again. A slide with
no beat speaks its words when you press Play on it, and auto pace waits 2.2
seconds on it.

ElevenLabs audio is cached in `~/Library/Caches/app.september.keyboard/present-audio`,
one MP3 and one JSON of word times for each segment. The key is the SHA-256 of
the text, the voice, the model, and the voice settings, so a second run plays
with no request. Present fetches the audio of a beat only when the beat
plays. It fetches no beat ahead. Prepare Audio, or Shift-Command-A, fetches
every beat at once. If ElevenLabs fails, the system voice speaks the beat,
and Present goes on.

Settings opens the Settings window. Both windows take focus. The menu bar item
also opens them. After a press through `AXPress`, macOS refuses to activate
the keyboard. Then the window shows on top of the app in front, and it takes
the focus when the keyboard becomes active, for example after a click on the
window.

The Speech page of Settings sets the sound output, the speed, and the volume.
System Default follows the sound output of macOS. Another sound output routes
only the keyboard's speech and voice previews without changing the sound output
of macOS. If a saved sound output is unplugged, the keyboard falls back to the
system default until that device connects again.

## The layout of the keys

The keys use the 75% layout of a Keychron K2. `KeyboardLayout` holds the
rows. Each row is 16 units wide, and the weight of a key is its width in
units. A key spans its units and the gaps between them, so the key edges line
up from row to row.

- The top row has esc, F1 to F12, Screenshot, Forward Delete, and Lock Screen.
- The right column has Home, Page Up, Page Down, and End.
- The arrows sit under the right shift.
- The bottom row has Control, Option, Command, Space, Command, fn, Control, and
  the arrows. It has no right Option key.

### Key size

The Look page of Settings sets the key size: 48, 64, or 88 points. The
default is 48. The keyboard window draws at 48 points and scales as one unit
by the key size over 48. The keys, the input bar, the prediction rows, the
word row, and the mode buttons grow together. If the whole window does not fit
the width of the screen, it takes the largest key size that fits
(`KeySize.windowScale(fitting:baseWidth:)`). At 88 points the number row, the
function row, and the floating panels fold away, and the Arrange button hides.
Delete then takes the place of the backslash key at the end of the QWERTY row.
At 64 points the floating panels keep their size at 48 points.

Screenshot presses Shift-Command-4, and Lock Screen presses
Control-Command-Q. These shortcuts of macOS match the key code, so the
keyboard posts the ANSI key codes for 4 and Q on each layout. Both keys work
in Type mode and in Talk mode, and they keep a latched modifier for the next
key.

## Pressing and holding keys

The keys, the word row, the accents, the buttons of the shortcut panels, and
Cut, Copy, and Paste act when the mouse button goes down. The prediction
tiles, Speak, the mode buttons, History, the copied texts, the tabs, and the
Said list act when the button goes up, so a slide off the control cancels the
press. The Lock Screen key also acts when the button goes up, because a press
by mistake locks the Mac. A press through `AXPress` (Dwell, Switch
Control, Voice Control) acts at once.

A held key obeys the keyboard settings of macOS. `KeyPresser` applies them,
and each press reads them again:

- Key repeat: Delete, Forward Delete, Space, an arrow, the volume and brightness keys, and
  the characters that are not letters repeat after the delay of System
  Settings, at its rate. If key repeat is off, no key repeats. One rule
  covers the keys, the panel buttons, and the buttons of My Panel: an arrow,
  Delete, or Space repeats when Command and Control are off. For a panel
  button, only the modifiers of its own shortcut count. Thus a held
  Down button keeps the caret moving, and a held Shift-Down button extends
  the selection. With Command or Control, the key acts once. The modifiers,
  Return, Escape, Tab, and a character with a chord do not repeat. A
  sequence and text act once.
- Press and hold: if `ApplePressAndHoldEnabled` is on (the macOS default), a
  held letter shows its accents over the word row and does not repeat. A press
  on an accent replaces the letter. A press on any key closes the accents. If
  the setting is off, a held letter repeats. The accents are in
  `Resources/Accents/en.json`, copied from the press and hold table of macOS.
- Slow Keys: if Slow Keys is on (System Settings, Accessibility, Keyboard), a
  key acts only after the user holds it for the acceptance delay. If the user
  lets go before the delay, nothing happens. The keyboard reads `slowKey` and
  `slowKeyDelay` from `com.apple.universalaccess`.
- Typing aids: in Type mode, `TypingAids` does what the Apple Accessibility
  Keyboard does. A letter in an empty field or after the end of a sentence
  becomes a capital. The keyboard types the capital itself, so Shift stays
  off and no Shift event goes out. A space follows a period, a comma,
  and the other marks, except in a number, an email address, or a URL. If
  the next key is a mark, a closing bracket, or a digit, that space goes. A
  picked word ends with such a space too. Straight quotes become smart
  quotes. Each aid has a switch in Settings, Typing, and each is on by
  default. A password field and private text get no aid.
- Sticky repeat: if Sticky repeat is on (Settings, Typing), a tap on a key
  that repeats starts the repeat, and the repeat continues after the button
  goes up. The next tap on the same key stops the repeat. A tap on another
  control stops the repeat and does its action. Sticky repeat is off by
  default.
- Sticky Keys: one tap on a modifier latches it for the next key, a second tap
  locks it, and a third tap releases it, as Sticky Keys of macOS does. A
  tapped modifier goes down at the OS at once, so a click or a key from the
  hardware keyboard gets it too: Shift-click and Command-click work. A key
  from another source, or a click outside the keyboard, uses up a latched
  modifier. A panel button sends only its own shortcut. A latched, locked, or
  held modifier does not add to it, and the press uses up a latched modifier.
  `KeyboardController.perform(_:)` holds the rule. `OtherInputMonitor` listens for them. Its global monitors get the
  events of other apps. Its local monitors get the keys of Write and Settings,
  but not a click on the keyboard. The monitors need the Accessibility
  permission and not Input Monitoring. In Talk mode the
  OS holds no modifier. Before the app quits, also on SIGTERM and SIGINT, it
  releases the modifiers that it holds. A latched modifier key lights up. A locked modifier key has a stronger fill
  and a bar under its label. Shift shows a filled arrow when it is latched and
  the caps lock arrow when it is locked.

The keyboard also reads the modifiers that macOS holds. `OtherInputMonitor`
gets them from the same monitors, in the device bits of the event flags.
These bits show only the left and right modifier keys of the hardware. The
keyboard posts no device bits, so a modifier that the keyboard holds at the
OS is not in them. fn has no device bit. A modifier that macOS holds lights
its key, and each key of the keyboard carries it. The keyboard posts no down
or up for it until macOS releases it. The shortcut suggestions wait for the
hold delay of a modifier that macOS holds.

The keys show the state of the modifiers. While shift or caps lock is on, the
letters show capitals and the dual keys light up their shifted symbol.

The F-row sends the media keys of an Apple keyboard and shows their icons:
brightness, Mission Control, Spotlight, Dictation, Do Not Disturb, the track
keys, and volume. While fn, Control, Option, Shift, or Command is on, the row
shows F1 to F12 and sends the F-key with the modifiers. Caps lock does not
change the row. The media keys work in Talk mode too.

macOS ignores the Mission Control, Spotlight, Dictation, and Do Not Disturb
keys when an app posts them. Thus these keys take other routes:

- F3 opens `/System/Applications/Mission Control.app`.
- F4 presses the Spotlight shortcut of System Settings, symbolic hot key 64
  of `com.apple.symbolichotkeys`. If the user turned the shortcut off, the
  keyboard beeps.
- F5 presses the Start Dictation item of the Edit menu of the app in front.
  If the app has no such item, the keyboard beeps. The match is on the
  English title.
- F6 runs the Shortcut "Toggle Do Not Disturb". macOS gives an app no other
  way to change Do Not Disturb. To make the Shortcut, add the Set Focus
  action to a new Shortcut. Set the action to toggle Do Not Disturb. If the
  Shortcut is missing, the keyboard beeps.

## Render snapshots

Individual snapshots, for comparing against the design mocks without opening a
window:

```sh
swift run Keyboard --snapshot out.png            # Type mode in Messages, with the panels beside the keys
swift run Keyboard --snapshot out.png --talk     # Talk mode during speech
swift run Keyboard --snapshot out.png --write    # the Write paper in front
swift run Keyboard --snapshot out.png --mine     # My Panel with sample buttons
swift run Keyboard --snapshot out.png --clipboard  # the clipboard history, open
swift run Keyboard --snapshot out.png --mono     # mono variant
swift run Keyboard --snapshot out.png --light    # light appearance
swift run Keyboard --snapshot out.png --key-size 88  # the keyboard window at 64 or 88 points
swift run Keyboard --snapshot out.png --gallery  # the component library
swift run Keyboard --snapshot out.png --viewer   # the three tabs of the Debug panel
```

The keyboard snapshots use sample text. They read nothing from your apps.

Two flags change the sample text:

```sh
swift run Keyboard --snapshot out.png --typed "I would"                 # Type mode with this text in the field
swift run Keyboard --snapshot out.png --talk --typed "Can we"           # the Talk bar before Speak
swift run Keyboard --snapshot out.png --talk --spoken 4                 # Speak stops on word 4, counted from 0
swift run Keyboard --snapshot out.png --write --paper story.md         # the Write paper open above the keyboard
swift run Keyboard --snapshot out.png --write --paper a.md --paper b.md # two Write papers in the cascade
swift run Keyboard --snapshot out.png --write --paper talk.md --present --slide 2 [--subtitles] # Present above the keyboard
```

### Media of the keyboard page

`make landing-media` runs `scripts/landing-media.sh`. The script renders the
screenshots and the animations of the `/keyboard` page of the web app into
`apps/web/public/keyboard`. It renders each frame of an animation as a
snapshot, so it opens no window and reads nothing from your apps. The Write
frames use `--paper`, which places and draws the paper as
`WritePaperController` does, on a screen with 1,000 points above the keyboard. The script
needs ImageMagick and `cwebp` (`brew install imagemagick webp`).

Run it after a change to the look of the keyboard, the panels, Talk, or the
Write paper. Then look at the animations, and commit the files in
`apps/web/public/keyboard`.

## Write Lab

Write Lab runs the Write paper on its own, with the same `WriteController`
as the keyboard. Write Lab shows a stand-in for the keyboard bar at the bottom of
the screen. The bar shows the paragraph at the caret, as the keyboard reads it
for the predictions. Write opens the desk, and Documents turns the paper into
the desk.

```sh
make lab                                                # the bar and the paper
swift run WriteLab --demo                               # also types a sample document
swift run WriteLab --desk                               # also opens the desk of documents
swift run WriteLab --folder /tmp/notes                  # another folder of documents
swift run WriteLab --snapshot out.png [--dark]          # render the sample document and quit
swift run WriteLab --snapshot out.png --file notes.md   # render a file and quit
swift run WriteLab --snapshot out.png --file talk.md --present --slide 2 [--subtitles] [--dark]  # render slide 2 of Present
swift run WriteLab --debug                              # print the paper frames each second, and draw the paper to /tmp/writelab-<n>.png
```

Write Lab keeps its documents in `~/Library/Application Support/September/Write Lab`.
It never opens the documents of the keyboard in `~/Documents/September`.

The paper is as wide as the largest A4 page above the bar, and as tall as its
text. It grows up by one line at a time as you type. At the top of the page it
stops, and the text moves up, so the line that you type stays at the bottom.
With Reduce Motion on, the paper and the text move with no animation.

The demo calls the editor directly. It posts no key events, so it cannot type
into another app.

## The input bar

The bar above the keys mirrors the text field the user is typing into, read
back over the accessibility API with its caret and selection. Apps that expose
no text (Zed, a canvas, a page with nothing focused) fall back to an echo of
what Keyboard itself typed; password fields show nothing at all and leave no
copy behind. See `docs/concepts/input-mirroring.md`.

In Type mode, the bar, the sentence predictions, and the word row show only
when there is text input. That is a focused text field, a password field, a
field with private text, or an echo in an app that exposes no focused element.
A selection in a web page that the user only reads is not text input. The bar
shows at once. When the text input goes away, the bar hides after 300 ms, so
a move from one field to the next does not make it blink. The hidden parts
keep their space, so the keys do not move. In Talk mode and in the Write
window, the bar always shows. `InputBarVisibility` holds the rule.

To see what Keyboard can read out of the app in front:

```sh
swift run Keyboard --ax            # the focused field, right now
swift run Keyboard --ax --wait 5   # after 5s, so you can click into another app
swift run Keyboard --ax --tree     # plus that app's accessibility tree
swift run Keyboard --ax --context-shape --wait 5   # the shape of the text around the field
```

`--context-shape` prints each element of the window that has text or leads to
the focused field. It prints the shape of each text and none of its words: a
capitalized word is `W`, another word is `w`, and digits are `9`. `dy` is the
distance from the top of the field, and a negative `dy` is above it. Add
`--electron` to ask Chrome and Electron apps for their full tree first. The
probe prints 400 lines or fewer. To print more, add `--lines 3000`. The
probe also prints what the text on screen step reads, as shapes.

## Text on Screen

In Type mode, the sentence predictions can read the text near the focused
field, such as the messages of a chat. The switch is on the Predictions page
of Settings. It is off until the user turns it on. While it is off, the
keyboard reads nothing.

The keyboard reads the text when the focus moves, when another app comes to
the front, and when the field empties after a send. The read runs off the main
thread and stops after 300 ms. It keeps the newest 1,500 characters. The
keyboard never reads a password field or a field with private text, and it
never logs the text.

An app with a rule file gets an exact read. The rule is
`Sources/SeptemberKit/Resources/Context/<bundle id>.json`:

```json
{
  "name": "WhatsApp",
  "title": {"match": {"identifier": "NavigationBar_HeaderViewButton"}, "attribute": "description"},
  "conversation": {"identifier": "ChatMessagesTableView"},
  "message": {"match": {"identifier": "WAMessageBubbleTableViewCell"}, "attribute": "description"}
}
```

A match uses `identifier`, `role`, `subrole`, or more than one of them. An
`attribute` is `value`, `description`, `title`, or `placeholder`. The read
finds the first `conversation` element, then the text of each `message` in it.

An app with no rule file gets the general rule. The general rule reads the
static text that comes before the field in reading order. It skips navigation
landmarks, such as a sidebar, and the text of other fields.

To add a rule for an app:

1. Run `swift run Keyboard --ax --context-shape --wait 5`, and click into the
   field of the app.
2. In the output, find the identifier of the container and of each message.
3. Add `<bundle id>.json` with these identifiers.
4. Run the probe again. Make sure that the `extracted with the rule of` lines
   show the messages.

## The Debug Panel

The Debug panel is a second window at the right edge of the screen. It has the
same height as the keyboard. It has three tabs:

- **Context** shows the last prediction context: the field text with the caret
  and the partial word, the text on screen, and the Said lines. It also shows
  the instructions and the prompt that went to the model, the sentences that
  fit the field, the answers that the engine dropped, the time of the answer,
  and the word completions.
- **Records** shows each table of `keyboard.sqlite` with its count of rows.
  Pick a table to see its first 100 rows. A table with a time column shows the
  newest rows first. This tab changes nothing.
- **Tree** shows the accessibility tree of the app in front. This is the tree
  that Keyboard reads to find the field that it types into.

The tree opens only the branch that leads to the focused element. Each other
element shows as a shut row with a count of its children. The element that gets
the keystrokes is the deepest row on screen. Each read of the tree costs many
round trips to the app in front, so the panel reads the tree only while the
Tree tab shows. While the Tree tab shows, the tree reads again when the focus
moves, when the app in front changes, and every 2 seconds. It also reads when
the tab opens and when you push the refresh button. The Records tab reads its
tables in the same way, only while it shows.

For a password field or private text, the Context tab shows no text of the
field, and the Tree tab shows no value on the focused element.

The panel is off at launch. To show or hide it, use **Debug Panel** in the
menu bar item. The
keyboard centres in the space that is left, so the two windows do not overlap.

## Input method

The app is also a palette input method, as the Apple Accessibility Keyboard
is. At its first start from `/Applications`, it copies itself to
`~/Library/Input Methods`, opens the copy, and quits. To allow the input
method, press **Turn On…** in Settings, Typing, and confirm in System
Settings. The input method
reads the focused field and puts a picked word in with one edit. Where an app
gives no input client, the keyboard uses accessibility and keys. `make run`
and `make dev` run the bare binary, which is no input method. See
`docs/concepts/keyboard-input-method.md`.

## Accessibility permission

Keyboard sends keystrokes with `CGEvent.post`, which macOS only allows to apps
the user has trusted in **System Settings ▸ Privacy & Security ▸ Accessibility**.
The app cannot be sandboxed for the same reason.

`CGEventSink` posts each key to the session tap, with the fields that the
Apple Accessibility Keyboard sets. The source of each event has the user data
`Keystroke.sourceMarker`. Each key event has the keyboard type of the Mac. An
arrow, a navigation key, Forward Delete, and an F-key have the Fn flag, as from
a hardware keyboard. The repeats of a held key have the autorepeat field.
Text that no key types goes out as one event pair for each character.

macOS grants that trust to a *(bundle id, code signature)* pair. Signing ad-hoc
mints a new signature on every build, so the permission is revoked each time you
rebuild. To keep it:

1. Keychain Access ▸ Certificate Assistant ▸ **Create a Certificate…**
2. Name `Keyboard Dev`, identity type *Self Signed Root*, certificate type
   **Code Signing**.
3. Rebuild. `make app` picks the identity up automatically.

Until permission is granted the keyboard still runs and shows a banner; keys
just do not reach other apps.

## Shortcut suggestions

In Type mode, the shortcuts of the app in front take the place of the input
bar in two cases:

- No text field has focus.
- Command or Control is on. This is a modifier key of the keyboard that is
  latched or locked, or a modifier key of the hardware keyboard that you hold
  for 0.4 seconds. Only the shortcuts that hold all the modifiers that are on
  show. The sentence predictions of a text field stay above the shortcuts.

The shortcuts are panel buttons in one row, 12 at most. A button shows only
its keys. Its name shows above it on hover, and its accessibility label holds
the name and the keys. A press presses the keys in the app and ends a latched
modifier. The shortcuts are the menu items of the app with a chord. The
shortcuts that you press most in this app come first, and the others keep
the menu bar order. The keyboard reads the menu bar through accessibility
when a suggestion needs it, and keeps the read until another app comes to
the front. After each press on the bar, the shortcuts take the new order at
once.
The suggestions leave out the Apple menu, which holds Log Out and Lock Screen,
and the menu items that are off. They also leave out a chord that a keypad or
the Cut, Copy, and Paste buttons already have, such as Undo. The app menu, with Hide and Quit, comes last.
Talk mode and the Write window show no shortcut suggestions.

## Stored data

The Keychain holds the secrets:

- The ElevenLabs key is in the service `com.september.keyboard`, account
  `elevenlabs`.
- If the September desktop app has a key in `com.september.desktop`, Settings
  can copy it. macOS asks one time before the keyboard reads it.
- The text of each private text button is in the service
  `com.september.keyboard.private`. If the Keychain has no text for a
  button, or cannot read it, a press on the button types nothing and beeps.
  The latched modifiers stay for the next key.

Write keeps each document as a Markdown file in
`~/Documents/September`. The sentence history, the Talk history, the clipboard
history, and the buttons of My Panel and their presses are in
`keyboard.sqlite` in `~/Library/Application Support/September Keyboard`. Only
the user can read this file.

## Tests

Tests are a plain executable with a ~40-line harness in
`Tests/KitTests/Harness.swift`. Run them with `make test`, which runs
`swift run KitTests`. Xcode is installed now, so swift-testing is available.
To move to it, change the target to `.testTarget` and replace
`test`/`expect` with `@Test`/`#expect`. Then change the `test` target of the
Makefile to `swift test`. The test bodies change very little.

The tests cover keystroke dispatch, controller state, input mirroring, panels,
accessibility-tree behavior, and each part of the keyboard. The wiring between
the parts is in `Tests/KitTests/IntegrationTests.swift`. Visual tokens and exact layout measurements
are reviewed outside the executable suite.

## Design system

Tokens, sizes and the two keyboard variants come from
[issue #10](https://github.com/sonnes/september/issues/10). Where the issue body
and the spec sheet disagree, the issue body wins.

The keyboard follows the system light/dark setting. Every token is a
`ThemeColor` — the issue's palette in the dark column, a derived one in the
light column — resolved against the appearance it is drawn in, with no setting
of its own.
