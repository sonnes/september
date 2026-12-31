# app

This package is the September Keyboard app. It joins `keys`, `data`, `mac`, `speech`, and `write`, which do not know each other.

| File | Holds |
|---|---|
| `main.blood` | The start of the app and of a snapshot, and the message for a broken app |
| `live.blood` | `App`: the running app with its windows, polls, menu bar item, and events of macOS |
| `places.blood` | `Places`: where each window is, its scale, and its grip |
| `store.blood` | The files of the settings, the voice, and the places |
| `session.blood` | `Session`: the state of the keyboard and the rules that join its parts |
| `control.blood`, `msg.blood` | Each control that the user can press, and what a window sends to the app |
| `services.blood` | The services of `data` over `mac` |
| `bar_visibility.blood` | When the input bar shows, and for how long |
| `my_panel.blood` | The buttons of My Panel in the database |
| `settings.blood`, `form_field.blood` | `SettingsWindow`: the state of the Settings window, its actions, and its text fields |
| `resources.blood` | The JSON files of the panels, the accents, and the context rules |
| `paint.blood` | `Ink`: the tokens, the sizes, and the fonts of `keys` as types of `ui` |
| `view_*.blood` | The views. `view_screen.blood` puts the keyboard window together. `view_settings.blood` is the Settings window, with the controls of `view_form.blood` |
| `snapshot.blood`, `snapshot_samples.blood`, `sample.blood` | A PNG of the keyboard with sample data and no window |

## Rules

- A key or a panel button acts when the pointer goes down. A control that speaks, opens a window, changes the mode, or types a whole sentence acts when the pointer comes up. `on_down` and `on_up` in `paint.blood` give a control its label and both ways to press it.
- `Session` reads no clock. Each call gets a `Now`.
- Never log or print the text of a field, a copied text, a sentence, or a private text.
- Colours blend in sRGB with `over` before they go to `ui`, because `ui` blends in linear light.

## Write

The windows of Write belong to this app, so macOS cannot tell them from the Settings window. Write reports its focus, and `Session.write_key_changed` makes it the target of the keyboard. Then:

- The bar shows the paragraph at the caret, and My Panel gets a tab with the keys of the paper, the desk, or Present.
- A picked word goes into the paper with one edit.
- The keyboard reads no screen and no menu, and it keeps no sentence of Write.
- The window buttons move the window of Write in front.

The documents are in `Documents` in the folder of the app. The Swift app keeps its own in `~/Documents/September`, and this app never opens them.

## The loop

`Runner.next` of `ui.app` wakes every 16 ms while the app has more than one window, and `Runner` draws every window after each message. So the loop in `main.blood` does this:

1. `App.work` takes the events of macOS and does each poll that is due. It uses no message of `ui`.
2. `App.redraw_windows` asks `ui` to draw only the windows that the work changed. `Redraw` names them. A poll that finds nothing new draws nothing, and the caret draws only the keyboard window.
3. After a change, `Runner` gets a few turns. Then the app sleeps in `mac.App.wait` until an event comes or `App.sleep_time` ends.

While the Settings window is open, `Runner` waits, because its text fields use timers of `ui`.

## Run

`make app` in `apps/keyboard-blood` builds and signs the app. The app keeps its files in `~/Library/Application Support/September Keyboard Blood/`. These flags are for checks:

- `--snapshot <png>` draws sample data and opens no window.
- `--silent` makes no sound and no request, and does not use the Keychain.
- `--write` or `--desk` with `--snapshot` puts Write in front. `--documents <folder>` also draws its paper or its desk above the keyboard.
- `--folder <path>` keeps the files in another folder.
