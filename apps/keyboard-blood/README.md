# September Keyboard in Blood

The floating keyboard of `apps/keyboard`, written in Blood 0.0.28. It has its own bundle ID, `app.september.keyboard.blood`, and its own folder, so it runs beside the Swift app. The papers and the desk of Write are the Swift ones, in a static library.

The panels, the accents, the context rules, the icon, and the entitlements come from `apps/keyboard`.

| Target | Does |
|---|---|
| `make app` | Builds and signs `.build/September Keyboard Blood.app` with the `Developer ID Application` identity |
| `make snapshots` | Draws the keyboard, the Settings pages, and Write with the documents of `pkg/write/samples` into `.build/snapshots`, with no window |
| `make test`, `make check`, `make lint` | The checks. Do not run two of them at the same time |
| `make clean` | Removes `.build` |

| Package | Holds |
|---|---|
| `pkg/keys` | The keys, the panels, the layout, and the design tokens |
| `pkg/data` | The database, the histories, and the predictions |
| `pkg/speech` | The voices and the ElevenLabs account |
| `pkg/mac` | The calls to macOS |
| `pkg/mac-probe` | A check of `mac` on a real Mac |
| `pkg/write` | Write: `SeptemberKit` of `apps/keyboard` behind a C interface |
| `pkg/app` | The app, which joins the other packages |
