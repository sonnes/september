# write

The Write window of September Keyboard in Blood: the papers with the Markdown editor, and the desk with the documents. It is the Swift code of `apps/keyboard`, because an editor of Blood UI allows one font.

`swift/build.sh` compiles the sources of `apps/keyboard/Sources/SeptemberKit` into a static library, and `swift/Bridge.swift` into a second one. Git does not hold them. Run it once before the first `blood` command, or use `make`, which runs it when a source changed. `apps/keyboard` has no change and no file for this.

| File | Holds |
|---|---|
| `write.blood` | The service `Write`, its live layer, and `draw_over` for a snapshot |
| `memory.blood` | `Write.Memory` with `WriteControl` for the tests, and `Write.Null` |
| `swift/Bridge.swift` | The C interface over `WriteController`, and its host |
| `swift/Probe.swift` | What a check does to Write in place of the user |
| `swift/Snapshot.swift` | A picture of the paper or the desk over a picture of the keyboard |
| `samples/` | The made-up documents of the snapshots |
| `swift/Resources.swift` | The resource bundle that SwiftPM makes for the Swift app |

## How a change reaches the app

`WriteController` tells its host about the focus, the screen, and the caret. The bridge keeps the kind of the change, and writes one byte to a pipe. `mac.App.wait` watches `Write.fd()` and ends the sleep of the app. The app calls `Write.take()`, then reads `Write.state()`. No event holds the text of a document.

`loop_tests.blood` proves that a paper lives in the event loop of `ui.app.Runner`: a main-actor task ends, the delayed save writes the file, and an event reaches the window, all while the loop waits. The panel of the test stays hidden, and the paper is on no screen.

## Rules

- Call every function on the main thread.
- A check gives `open` its own folder and its own trash.
- Never log or print the text of a document.
