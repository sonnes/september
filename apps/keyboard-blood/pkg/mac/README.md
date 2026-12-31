# mac

The calls to macOS for September Keyboard in Blood. The app gets each area as a Blood service, and a test replaces the service with a fake.

## Build

Git does not hold the Swift library. Build it once before the first `blood` command:

```sh
pkg/mac/swift/build.sh
blood test
blood check
blood lint
```

## Use

A package that uses `mac` needs `allow_ffi: true` in its `Dep`. The app provides `mac.Live`. A test provides `mac.Memory`. `VoiceControl`, `PlayerControl`, and `ElevenLabsControl` read what the app spoke, played, and asked for.

| Service | Area | Native file | Fake |
|---|---|---|---|
| `Events` | The queue of changes and its pipe | `bridge.m` | `Events.Memory` |
| `Keys` | Key events, text, media keys, and scroll | `keys.m` | `Keys.Memory` |
| `Layout` | The keyboard layout | `layout.m` | `Layout.Null` |
| `Focus` | The focused field and the text near it | `focus.m`, `field.m`, `ax.m` | `Focus.Memory` |
| `InputMethod` | The input method server | `input_method.m` | `InputMethod.Null` |
| `Hardware` | Keys and clicks from other input | `hardware.m` | `Hardware.Null` |
| `Windows` | Menus, the focused window, and screens | `windows.m` | `Windows.Null` |
| `Clipboard` | The general clipboard | `clipboard.m` | `Clipboard.Memory` |
| `Language` | Word candidates and sentences | `language.m` | `Language.Null` |
| `Voice` | The macOS voices | `voice.m` | `Voice.Memory` |
| `Player` | The audio of ElevenLabs | `player.m` | `Player.Memory` |
| `Outputs` | The sound outputs | `outputs.m` | `Outputs.Null` |
| `ElevenLabs` | The requests to ElevenLabs | `elevenlabs.m` | `ElevenLabs.Memory` |
| `Intelligence` | The model of Apple Intelligence | `intelligence.m`, `swift/` | `Intelligence.Null` |
| `Keychain` | Generic passwords | `keychain.m` | `Keychain.Memory` |
| `App` | Permission, menu bar item, windows, and appearance | `app.m` | `App.Null` |

## How a change reaches the app

1. A native file calls `mac_emit`, on any thread.
2. The queue writes one byte to the pipe when it gets its first event.
3. `App.wait` watches `Events.fd()` and ends the sleep of the app. An app that lets `ui.app` wait uses `Shell.fd`.
4. The app calls `Events.take()` on the main thread, then reads the new state from the service of the area.

`mac-probe/loop_tests.blood` proves both ways, and `mac_probe.main` proves it with the loop of a real app.

A call with a slow answer gives an ID. An event with the same ID says that the answer is ready, and `take` hands it over one time.

Call every service on the main thread. The answers of macOS arrive only while the main run loop runs. Blood UI runs it. A program with no Blood UI uses `RunLoop.run`.

## Rules

- No event holds the text of a field, a copied text, or a key.
- Text ranges are in UTF-16 units, as macOS counts them.
- `Rect` counts from the bottom left of the main screen. `Point` counts from its top left.
- The app names a window by its title, so each window needs a different title.
- The class of the input controller is `SeptemberBloodInputController`. The `Info.plist` of the app names it.
- `InputMethod` never registers or selects the input source.

## Probe

`mac_probe` calls the read-only functions on this Mac. It prints counts and states, and never a text:

```sh
blood run mac_probe.main
```
