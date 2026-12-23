---
title: Keyboard session (macOS)
description: KeyboardSession joins the parts of the Mac keyboard. The views and the app shell call it, and it tells each part what changed.
package: keyboard
---

# Keyboard session (macOS)

`KeyboardSession` joins the parts of the keyboard. The views and the app shell
(`AppDelegate`) call the session. The session tells each part what changed.

The session is in `apps/keyboard/Sources/SeptemberKit/Integration/KeyboardSession.swift`.
It runs on the main actor. The checks are in
`apps/keyboard/Tests/KitTests/IntegrationTests.swift`.

## The parts

| Part | Type | What the session does with it |
|---|---|---|
| The keys and the field | `KeyboardController` | Reads the input, the mode, the active modifiers and `keyCodeMap` (updating key caps live across Shift, auto-Shift, Option, Control, Command, and input-source changes), and the private state. Types the text of a prediction. |
| The predictions | `PredictionEngine` | Feeds it with the field, or with the Talk bar and the Said list. |
| The voice | `Speaker` | Speaks the Talk bar and the phrases, and stops them. Gives Talk mode its voice. |
| The Write panel | `PanelStore` | Takes the paper keys or the desk keys while Write is in front. |
| My Panel | `UserPanelStore`, `UsageStore` | Counts the presses and ranks the buttons of Mine. |
| The input bar | `InputBarVisibility` | Shows the bar and the suggestions only when there is text input. |
| The clipboard | `ClipboardHistory`, `ClipboardAccess` | Pastes a copied text, and does Cut, Copy, and Paste in each mode. |

`init` takes a `FrontAppReading`. It reads the menu shortcuts and the text on
screen of the app in front, for a process ID. The app passes
`AXFrontAppReader`, which reads them through accessibility and holds the
context rules. See [Shortcut Suggestions](#shortcut-suggestions) and
[The Text on Screen](#the-text-on-screen).

`init` also takes a `WriteReading`. It gives the paragraph at the caret of
the Write paper, or the Find query of the desk. The app
passes its `WriteController`. The keyboard cannot read its own window through
the accessibility API.

The views read these values of the session:

- `speakMode`: Speak, Stop, or off. Speak shows only in Talk mode.
- `spokenWord`: the word that the voice speaks now, as a range in the text of
  the Talk bar. It is `nil` when the Talk bar does not hold the spoken text.
- `writePanel`: the keys of the Write paper or the Write desk while Write is
  in front. It is `nil` for another app.
- `panelTab`: the Write tab or the Mine tab of My Panel. Without Write in
  front, My Panel shows only Mine.
- `mineButtons`: the buttons of Mine, most used first.
- `userPanelError`: the reason that My Panel could not read its buttons.
- `isHistoryOpen`: true while the clipboard history shows in the place of the
  predictions.
- `historyPage`: the page of the history. Page 0 holds the newest texts.
- `canCutOrCopy`: true for a selection in the field, for an app that shows no
  field, and for text in the Talk bar. False for a password field.
- `canPaste`: true when the clipboard holds text.

## Start

`KeyboardAssembly` builds the controller and the session, and loads the
Phrases panel. The app and `--snapshot` both use it. The app gives it the
event sink, the database, the clipboard of macOS, the reader of the app in
front, the voice, Write, and the predictions. `--snapshot` gives it sample
parts and a scheduler with no delays. The assembly also makes
`KeyboardSettings` from the defaults. A change of the style or of the Return
key of Talk mode applies to the controller at once.

`init` of the session does these steps in this order:

1. It gives the voice to Talk mode (`controller.talk.speech`).
2. It sends each chord of the keys to `chordPressed(_:)`.
3. It ranks My Panel.
4. It starts to observe the parts.
5. It reads the clipboard for `canPaste`.
6. It does the first update.

## The update

The session observes `objectWillChange` of the controller, Talk mode, the Said
list, and the voice. `objectWillChange` fires before the publisher stores the
new value, so the update waits one turn. One update runs for all the changes of
that turn.

An update does these steps in this order:

1. It feeds the predictions. In Type mode, the input is the field, with the
   text on screen when its switch is on, and the bundle identifier of the
   focused field or frontmost app as `appContext` (or empty when Write is in
   front). When `history.sentences` is on and the field is not private, the
   engine retrieves up to six BM25-scored historic sentences from
   `PersonalLanguageModel` for the Type-mode prompt. In Talk mode, the input
   is the Talk bar, and the lines of the last hour of the Talk history are
   the conversation. Private text gives the predictions no input. The engine
   shows sentence predictions only after the user types in the field.
   `focusMoved()` and an app switch start a new field.
2. If the speech ended after the last update, it tells Talk mode. Talk mode
   then empties the bar.
3. It sets `speakMode`. In Talk mode, Speak is on when the bar has text. In
   Type mode, Speak is off.
4. It sets `spokenWord` in Talk mode.
5. It sets `canCutOrCopy`.
6. It sets `shortcuts`. See [Shortcut Suggestions](#shortcut-suggestions).

The input bar does not wait for the turn. The session takes the focused field,
the input, the mode, and the app in front from their publishers. Then it tells
`InputBarVisibility` if the bar must show. The shortcut suggestions use the
same result.

My Panel ranks Mine again only when an app comes to the front, so a button
never moves while the user aims at it. A change in the My Panel page of
Settings ranks Mine at once, because the user is in the Settings window.

## Calls from the app shell

### An app comes to the front

`FocusWatcher` follows the app in front. For a new app, the calls come in this
order:

1. `appActivated(_:)`. The `FrontAppTracker` of the session decides between
   Write and another app. It gives a `FrontTarget`: `.app(FrontApp)` or
   `.write(WritePanel)`. Nothing changes for the keyboard process itself or
   for the app that is already in front.
2. For a new target, the controller clears the text of the last app. The
   clipboard history closes. Then `writePanel` changes, and Mine takes its
   new order.
3. `focusMoved()`. The private state of the last field ends.
4. `focusChanged(to:)` with the field of the new app.

If the field of the new app comes before `appActivated(_:)`, the controller clears
it, and the bar stays empty. For this reason, `FocusWatcher.onAppChanged` is
the only observer of the app switch.

### The focus moves in the same app

1. `focusMoved()`, only for a different element. New text in the same element
   is not a focus move, so private text stays hidden until the focus leaves its
   field.
2. `focusChanged(to:)` with the new field. The session gives the field to
   `controller.focusChanged(to:)`.

### The text on screen

The session decides when to read the text near the field, and if it can read
it. It reads the text after these events:

- Another app comes to the front.
- `focusMoved()`.
- `focusChanged(to:)` gives an empty field after a field with text. The user
  sent the text, and the text above the field changed.
- The switch `PredictionEngine.screenEnabled` turns on.

The read waits `screenReadDelay` (0.15 seconds) on the scheduler of the
session, because other apps move the focus late after a switch. A newer
event cancels the read that waits or runs, so an app switch reads one time.
When the wait ends, the session reads only if these conditions are true. The
same gate decides if an update gives the text to the predictions:

- The switch is on.
- The keyboard is in Type mode.
- Another app is in front, not Write.
- The bar shows the text of the field (`controller.hidesFieldText` is
  false): no private text and no password field.

A read that ends after another app came to the front is dropped. Each new
read clears the text of the last read. Thus a cancelled read and a read that
the gate refused leave no text. Turning off the switch cancels the read.

### The Write paper

The Write paper is in the keyboard process, and the keyboard cannot read its
own window through the accessibility API. When the paper becomes the key
window, the app calls `writeKeyChanged(true, panel: .paper, front: nil)`, and
the session reads the caret from its `WriteReading`. When the paper stops
being the key window, the app gives the app in front, and the session
returns it as the new target. Then the editor reports the paragraph at
the caret after each edit and each caret move. The app is the `WriteHost` of
`WriteController`, and it gives the paragraph to `writeCaretMoved(_:)`. The
session makes a focused field named Write from the paragraph, sends it to
`controller.focusChanged(to:)`, and records if the document has text. While another app is in front, the session ignores the
caret of Write.

The desk of Write is the other window of Write. When the paper turns into the
desk, the app calls `writePanelChanged(.desk)`, so the Write tab shows the
Documents keys, and the session reads the caret again. The desk reports its
Find query in place of the paragraph.
When the desk turns back into the paper, the app calls
`writePanelChanged(.paper)`. A switch between the paper and the desk changes
only the keys and the caret.

More than one paper can be open. The active paper reports its caret, and a
paper that becomes active reports its caret at once. A move of the focus from
one window of Write to another is no change of the key window:
`WriteController` sends `writeKeyChanged(false)` only when no window of Write
is key on the next turn. The history, the echo, and the order of Mine
stay.

The tools of a paper are in the header at its top, so they never take the
focus: New, Documents, Share, and Close act on a press, and the caret stays
on the paper. The share panel below Share is a panel that never becomes the
key window. While it is open, Up, Down, Return, and Esc on the paper go to
the panel, so the paper stays the key window, and the session sees no change.
Copy Image puts PNG and file items on the clipboard with no text, so the
`ClipboardWatcher` of the session keeps nothing. A close of a paper hands the
focus to the next paper at once, before the closed paper fades, so the
session reads the caret of the next paper with no wait.

### The clipboard changes

macOS has no notification for a change of the clipboard. The session makes a
`ClipboardWatcher`, and a timer of the app calls `pollClipboard()` every 0.5
seconds. A poll with no change compares one number. For each change, the
watcher adds the text to `ClipboardHistory` and calls `pasteboardChanged()`.
The watcher keeps no copy in these conditions:

- The copy has a type of `ClipboardWatcher.skippedTypes`. Password managers
  set these types (nspasteboard.org).
- The copy is a file, or it has no plain text.
- The bar hides the text of the field (`controller.hidesFieldText`): the
  field is a password field or holds private text.

The text on the clipboard at launch does not go into the history.

## Calls from the views

| Call | From | What happens |
|---|---|---|
| `type(_:)` | A prediction tile | Types into the app in Type mode, or into the Talk bar in Talk mode. |
| `pickWord(_:)` | A word completion | Types the rest of the word as `type(_:)` does. The engine keeps the word until the user submits the text. |
| `speakPressed()` | Speak | See [Speak](#speak). |
| `pressMine(_:)` | A button of Mine | Counts the press for the order of Mine, then does the action. |
| `pressShortcut(_:)` | A shortcut suggestion | Presses the chord of the suggestion in the app. A latched modifier ends. The press counts toward the order of the shortcuts of the app. |
| `toggleHistory()` | History | Shows the clipboard history in the place of the predictions, on its newest page, or shows the predictions again. An app change and a mode change close the history. |
| `olderPage()`, `newerPage()` | Older and Newer | Turns the pages of the history. |
| `pasteClip(_:)` | A copied text | See [The Clipboard](#the-clipboard). |
| `cut()`, `copy()`, `paste()` | Cut, Copy, and Paste | See [The Clipboard](#the-clipboard). |

## Picked Words

The word row merges `PersonalLanguageModel` next-word and context-scored
prefix completions with the candidates of macOS (`CandidateCompleter` and
`PersonalWordCompleter`), keeping spell-checker corrections, emoji
replacements, ranged digit completions, automatic capitals, and user casing
for words with non-initial capitals. The session also seeds non-private My
Panel text buttons into `PersonalLanguageModel` in memory at launch and when
My Panel changes in Settings. The engine keeps each word that the user picks.
The user submits the text with Return in Type mode or with Speak in Talk mode.
Then the engine tells macOS about each picked word:

- If the text still holds the word, the response is accepted.
- If the user changed the word, the response is edited.

A new field and a new app clear the picked words, and nothing is recorded.
Private text and a password field record nothing.

## Sentence History

The same submit also records the sentences of the whole field, or of the Talk
bar, into `SentenceHistory` with context `talk` in Talk mode or `appContext`
in Type mode, and updates `PersonalLanguageModel` online. Each sentence adds
one use per field. `focusMoved()` starts the count again. With the Write
window in front, the session calls `submit(keepsSentences: false)`, because
Write keeps its text in its documents. While the user types, the history
column of the stack cascades whole-sentence prefix matches from
`SentenceHistory` into mid-sentence suffix continuations and confidence-gated
5-gram beam phrases from `PersonalLanguageModel`, deduplicated by first
predicted word. Clearing or turning off the history wipes both stores at once.
See [keyboard-storage.md](keyboard-storage.md).

## Shortcut Suggestions

In Type mode, `shortcuts` holds the shortcuts of the app in front when no
text field has focus, or when Command or Control is on. The view shows them
in the place of the input bar. Otherwise `shortcuts` is empty, and the bar
shows. Talk mode and the Write window have no shortcuts.

- The shortcuts come from `AppShortcut.suggestions(menu:modifiers:excluding:)`:
  the menu items of the app with a chord. Each chord shows one time. The
  session excludes `PanelStore.keypadShortcuts` and `ClipboardShortcut.all`,
  so a chord that a keypad or a clipboard button has does not show again.
- `AppShortcut.ranked(_:app:by:)` puts the shortcuts that the user pressed
  most in this app first. A tie keeps the menu bar order. The session ranks
  the menu when it reads it. `pressShortcut(_:)` adds one press in the
  `shortcut_use` table, and then ranks the menu again.
- The session reads the menu with `FrontAppReading.menuShortcuts(pid:)` for
  the app in front. It reads only when it needs shortcuts, and keeps the
  result until the next app change.
- The modifiers that are on are the modifiers of the keys, latched or locked,
  and the modifiers that macOS holds. When the shortcut bar shows (because no
  text field has focus, or because Command or Control is on), clicking Shift,
  Control, Option, or Command filters the bar to chords that hold all active
  filter modifiers.
- The session reads the modifiers that macOS holds from
  `controller.modifiers.mac`. It waits `modifierHoldDelay` (0.4 seconds)
  before a held Command or Control counts, so a quick chord does not change
  the stack. A release, or a change while the shortcuts show, counts at once.

## Speak

Speak shows only in Talk mode. `speakPressed()` does one of these:

- During speech, it stops the voice, and the text stays in the bar.
- Otherwise, it speaks the bar, and the text goes to the Said list.

In Type mode, `speakPressed()` does nothing.

## The Clipboard

In Type mode, the clipboard actions go to the app in front:

- Cut, Copy, and Paste press Command-X, Command-C, and Command-V.
- `pasteClip(_:)` puts the text on the clipboard and moves it to the newest
  place of the history. Then it presses Command-V.

In Talk mode, the clipboard actions act on the Talk bar, and the app in front
gets no events:

- Copy puts the text of the bar on the clipboard. Cut also clears the bar.
- Paste types the text of the clipboard into the bar.
- `pasteClip(_:)` types the copied text into the bar.

A press on a copied text closes the history.

## Checks

`settle()` waits until the parts take the last change: the read of the Write
window, the read of the text on screen, the pending update, and the request
of the predictions. An update can start another update, so `settle()` waits
again until no update is pending. The wait before a read of the text on screen
runs on the scheduler, so a check moves its `FakeClock` past `screenReadDelay`.
A check calls `settle()` before it reads a result.
