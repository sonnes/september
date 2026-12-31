# keys

The part of September Keyboard that decides what each press does. It takes a
press and the state of the field, and returns a list of effects, such as post
keys, type text, or speak. It calls no macOS API, starts no timer, and reads no
file. The app package joins it to `mac` and `data`.

It is a port of `apps/keyboard/Sources/SeptemberKit`.

## The controller

`Keyboard` is one state struct. The app keeps it in the state of its
`ui.app.Runner`, calls it from the update function, and does the effects in
order.

```blood
let board: keys.Keyboard = keys.Keyboard.new(accents, key_map)
let effects: Vec<keys.Effect> = board.down(.Key(key), now)
board.up(key.id)
if board.deadline() is .Some(at) { /* wake at that time */ }
let later: Vec<keys.Effect> = board.tick(now)
```

- `down` and `up` take the button of the mouse. `press` acts at once, for
  VoiceOver.
- `deadline` gives the time of the next Slow Keys, repeat, or pointer rest.
  Call `tick` at that time. An early or a late tick is safe.
- `focus_changed`, `focus_moved`, and `app_changed` follow the app in front.
- `Effect.ReadPrivateText` asks for a Keychain item. Give the text back with
  `private_text_read`.
- `Effect.PlaceWindow` goes through `WindowPlacer`.
- `Effect.Pressed` tells which button or control acted, so the app counts its
  uses.

## Files

| Files | What they hold |
|---|---|
| `keyboard`, `effect`, `talk`, `typing_tracker` | The controller, its effects, and Talk mode |
| `key`, `layout`, `key_size`, `key_face`, `accents`, `press_tracker` | The K2 layout and what a key shows |
| `modifiers`, `modifier_state`, `keystroke`, `virtual_key`, `media_key`, `keymap` | The keys to post |
| `key_presser`, `timing`, `scroll` | Slow Keys, repeat, press and hold, and the rest of the pointer |
| `field`, `mirror`, `snapshot`, `typing_aids` | The focused field and what the input bar shows |
| `panel`, `panel_action`, `panel_layout`, `app_shortcut`, `shortcut`, `shortcut_syntax` | Keypads and the shortcut suggestions |
| `user_button`, `my_panel`, `mine_pages` | My Panel |
| `accessibility_import`, `plist`, `hid_key_code` | The import from the Accessibility Keyboard |
| `window_placement`, `panel_placement`, `keyboard_position`, `geometry` | Where windows go |
| `context_rule`, `screen_context` | The text near the focused field |
| `design/` | Colors, sizes, and fonts, light and dark |

`MyPanel` changes nothing by itself. Each `plan_` function gives the writes to
the database and the Keychain, in order. Give each write to `apply` after it is
done.

`ScreenContext.read` reads the tree of another app through the `ScreenReader`
service. The app provides the layer.

## Privacy

A shown `PanelAction`, `Effect`, `PanelChange`, or `ScreenContext` holds no
text. `Plist` has no `Show`, because the panels of the Accessibility Keyboard
often hold passwords. Do not add a `Show` that prints a text of the user.

## Tests

```sh
cd apps/keyboard-blood
blood test
blood check
blood lint
```

The tests read the panels, the accents, and the context rule of the Swift app
in `apps/keyboard/Sources/SeptemberKit/Resources`, so both apps use the same
files. The app package passes the text of these files to `from_json`.
