---
title: Floating panel (desktop)
description: The desktop app has one window, a floating panel, that shows setup, Talk, Notes, Agent, Spaces, voices, settings, Help, and Present.
package: app-ui, desktop
---

# Floating panel

September Desktop has one Tauri window, `panel`. The panel floats above other
apps and shows Talk, Notes, and Agent for one space. Every other page of the
app opens in the panel too.

A user talks beside a call app. The panel keeps the composer next to that app.
The panel resizes to the full screen, and Settings > Panel turns the float off.

## Pages in the panel

| Task                                                  | In the panel                                                                       |
| ----------------------------------------------------- | ---------------------------------------------------------------------------------- |
| Setup                                                 | The panel is a normal window with a Dock icon until setup is done.                 |
| Talk, Notes, Agent                                    | A space-mode path, with the space button and the mode switch in the header         |
| Rename a space, delete a space, About                 | The More sheet, and the About tab                                                  |
| Export a note                                         | The note actions                                                                   |
| Edit a long note                                      | The user makes the panel larger.                                                   |
| Present a note                                        | The panel fills the screen while the overlay shows.                                |
| Spaces list                                           | All spaces in the space switcher, and Spaces in the More sheet                     |
| Voice choice and cloning, Eye tracker, Help, Settings | Rows in the More sheet. Each page opens in the panel body.                         |

## One set of screens

The panel shows the same `TalkScreen`, `NotesScreen`, and `AgentScreen` as the
web app. A second set of screens doubles the work for each later change to
Talk.

`useChrome()` in `packages/app-ui/blocks/chrome.tsx` tells a screen which
frame draws around it. It gives `"panel"` inside the `PanelContext` that
`PanelShell` in `packages/app-ui/layouts/panel.tsx` provides, and `"shell"`
everywhere else. In `"panel"`, `SpaceDock` renders nothing, and `ScreenHeader`
renders only the `h1` of the screen, which only a screen reader reads.
`PanelShell` draws `PanelHeader` in their place. `EditorProvider` and
`useActiveEditor` in the same file hold the one reference to the editor on the
screen, which the header and the rail type into.

The panel has no title bar. The macOS window buttons sit over the left end of
the indigo header, and a drag on the free space of the header moves the
window.

| Path              | Left         | Middle                                       | Right |
| ----------------- | ------------ | -------------------------------------------- | ----- |
| A space-mode path | Space button | The Talk, Notes, and Agent switch            | More  |
| Any other page    | Back         | The title of the `APP_NAV` page of the path  | More  |

The header is one scan group. While a switch scans the panel, the Pause scan
key shows before More. `PanelShell` mounts `ApplyAccess` and `InputLayer`, so
the panel takes the access profile. See `docs/concepts/access-profile.md`.

Back goes to the last space-mode path that the panel showed. If no such path
exists, Back goes to `/spaces`.

The mode switch is a `nav` named Space mode, and the open mode has
`aria-current="page"`. More opens the More sheet below the header. Each row of
the sheet is a 48-point key, and a row that has a shortcut shows its keys.

On a space-mode path, the More sheet holds Phrases, Voice controls, Rename
space, and Delete space. Sound output and Clear the draft show when they apply.
Below them, the sheet lists each page of `APP_NAV`: Spaces, Voice, Eye tracker,
Help, and Settings. The space sheet is named Voice controls, so that it is
different from the Voice page. Command-? opens `/help`.

The space switcher sheet lists the spaces by last use, All spaces, and New
space. A digit opens its row, or Command and the digit from the search field,
where a bare digit is part of the search. All spaces opens `/spaces`. With no spaces, a space-mode path shows
`No spaces yet` and New space.

The shared package cannot hide a window, so the desktop bootstrap gives
`PanelShell` one prop, `onHide`.

## One route tree

The window has one webview and one TanStack Query cache, so a write refreshes
every screen through its query keys. `src/main.tsx` builds one route tree with
`createAppRoutes` from `packages/app-ui/routes.tsx`.

The setup routes keep `OnboardingLayout`. All other routes sit under a layout
route that renders `PanelShell`. The Help routes need no finished setup. The
other app routes turn back to `/welcome` before setup is done, and a setup step
goes to `/spaces` after it is done.

| Path                                                                                                  | Screen                         |
| ----------------------------------------------------------------------------------------------------- | ------------------------------ |
| `/welcome`, `/choose`, `/profile`, `/connect`, `/finish`                                              | The setup steps                |
| `/`                                                                                                   | Redirects to `openingPath`     |
| `/spaces`                                                                                             | `SpacesScreen`                 |
| `/spaces/$slug/talk`, `/spaces/$slug/notes`, `/spaces/$slug/notes/$noteSlug`, `/spaces/$slug/agent`   | Talk, Notes, and Agent         |
| `/voice`, `/voice/clone`, `/eyetracker`, `/help`, `/help/$guideSlug`, `/settings` and its sections    | The pages of the app           |

`openingPath(saved, spaces, capabilities)` in `packages/core/rules/navigation.ts` gives the
saved `lastPath` only when that path is exactly one of these pages:

- A space-mode path whose space exists
- A path of `APP_NAV`, or `/voice/clone`
- A settings section
- A connection page of a known provider
- A Help guide that exists

Else it gives Talk of the space with the highest `updated_at`. With no spaces,
it gives `/spaces`.

## Width tiers

The panel resizes from 400×560 points to the full screen. Its layout has three
tiers:

| Tier    | Width                | Layout                                                                                                                                  |
| ------- | -------------------- | --------------------------------------------------------------------------------------------------------------------------------------- |
| Compact | Less than 560 points | One mood menu key replaces the five mood keys and opens a sheet of moods. Clear moves into the More sheet. Phrases and Voice controls open as sheets. |
| Regular | 560 to 899 points    | The composer and the history of the web app. The header has a Phrases key. Phrases and Voice controls open as sheets below the header. |
| Wide    | 900 points and more  | The full screens of the web app. Phrases and Voice open in the right rail.                                                             |

In every tier, Control-1 to Control-5 set the mood, and Control-0 clears it.

`tierFor` in `packages/core/rules/panel.ts` holds the thresholds. `PanelShell`
measures the width of the whole panel, not of the screen body, so the rail
does not change the tier. In the web app, the composer uses a CSS container
query on the screen body, so a phone also shows the mood menu key.

## Present

`PresentOverlay` opens over the panel, as in the web app. When it opens, it
calls `fullScreen(true)`. When it closes, it calls `fullScreen(false)`. On the
desktop, `platform.device.fullScreen` calls `panel_present`, which uses
`set_simple_fullscreen`. The panel fills the screen without a new macOS
desktop, so it works with the floating window level. The browser platform has
no `fullScreen`. See
[Present and export a note](note-present-export.md).

## Show and hide the panel

The panel starts hidden. `src/main.tsx` awaits `loadSettings`, mounts the
app, and shows the panel with `panel_show`. `src/window.ts` holds the panel
commands.
Before setup is done, the bootstrap calls `panel_setup(true)` first. When setup
becomes done, it calls `panel_setup(false)`, which applies the saved float
choice. If setup goes back to not done, it calls `panel_setup(true)` again.

The Dock icon follows the float choice. `policy(setup, float)` in
`src-tauri/src/window.rs` gives the activation policy, and `apply_float` sets
it on macOS:

| State             | Activation policy | Dock icon                                |
| ----------------- | ----------------- | ---------------------------------------- |
| Setup is not done | `Regular`         | Shows                                    |
| Float on          | `Accessory`       | Hidden. September is not in Command-Tab. |
| Float off         | `Regular`         | Shows                                    |

`apply_float` floats the panel only with the `Accessory` policy. So
`panel_setup(true)` also turns off always-on-top, all desktops, and the
floating level. The saved float choice does not change. `panel_show` does not
change the activation policy.

A click on the Dock icon shows the panel. The menu bar item holds Show Panel
and Quit September. Control-Option-Space shows the panel from any app. If the
panel is visible and is the key window, the key hides it. If another app owns
the key, the registration fails. `window::setup` logs the reason, and the menu
bar item still shows the panel.

The close button hides the panel, and the draft stays. `native/window.m` lets
the panel float above an app in full screen and follow the user to each macOS
desktop. Float on top in Settings > Panel turns this behavior off or on. It is
on by default.

## Limits

The panel is a normal Tauri window, not a nonactivating `NSPanel`. A click in
the panel makes September the active app, and the call app loses key focus. The
call and its sound continue.

A spike tried a nonactivating panel and merged no code. The `tauri-nspanel`
crate needs `macOSPrivateApi`, which rules out the Mac App Store. A nonactivating
panel can also lose Command-C, Command-V, Command-Z, and Command-Q.

The compact bar, reply to a selection, and snap to a screen edge from
`docs/mocks/2026-10-04-floating-panel.html` on the `archive/old-docs` branch
are not built.
