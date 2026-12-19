---
title: Shortcut panels (macOS)
description: Panels are grids of buttons in JSON. A button types text, presses a key combination, scrolls, or places the focused window. The keypads float beside the keys, and Write has its own panels.
package: keyboard
---

# Shortcut panels (macOS)

Panels are on each side of the macOS keyboard. SYSTEM, My Panel, and PHRASES
are on the left, with SYSTEM nearest the keys and PHRASES at the far left. TEXT and WINDOW are on the
right.
The panels show only in Type mode (`DetachedPanel.isShown(in:)`).
The PHRASES panel of Type mode holds the buttons of the Phrases panel of
Talk mode. A press in Type speaks the phrase through
`KeyboardSession.speakPhrase(_:)` and `SpeakText`, and the text of the field
does not change. A phrase button acts when it goes up, so the user can slide
off to cancel. In Talk mode, the same buttons put the phrase in the bar.
Cut, Copy, and Paste are buttons at the left of the input bar, so no keypad
has them. While Write is in front, My Panel has a Write tab with the keys of
the paper or of the desk. Each panel is a grid of buttons in a JSON file that
the app loads at launch.
The tools rail at the left of the Write paper is not a panel. Its buttons
(New, Documents, Share, and Close) are the cases of `WriteTool`.

The shortcuts of the app in front are not a panel. They come from its menu
bar and show in the place of the input bar. See the Shortcut Suggestions
section of [keyboard-session.md](keyboard-session.md).

The Apple Accessibility Keyboard uses the same model: `.ascconfig` bundles of
buttons with actions. September has no absolute layout and no modal editor.

## The model

```
PanelDefinition   title, columns, buttons, arrows
  PanelButton     id, label, symbol (SF Symbol), region, action
    WindowRegion  x, y, width, height, in fractions of the screen
    PanelAction   .shortcut(Shortcut) | .sequence([Shortcut]) | .text(String)
                  | .privateText(id) | .scroll(ScrollDirection)
                  | .window(WindowPlace)
  PanelBlock      columns, buttons
```

My Panel uses the same `PanelAction` and the same JSON for its buttons. Only
My Panel holds `.privateText`. Its JSON has no text and no ID, so it decodes
only with the ID of its button. `PanelAction` gives the keys label, the hint,
the spoken name, `isText`, and `holdBehavior` for both kinds of buttons. A
held button repeats only for a scroll or a key that repeats with the modifiers
of its own shortcut. `PanelLayout` places the buttons of a Write panel and of
Mine. A text button takes a whole row, and a key button fills the gap that an
earlier key button left.

`arrows` is an optional `PanelBlock` below the grid, with columns of its own.
No bundled keypad uses it. A keypad with three columns, in its grid or in its
arrows, is three buttons wide. System has three columns.

No keypad and no Write panel repeats a key of the keyboard, a button of
another keypad, or a clipboard button. System holds the shortcuts that are
the same in each app, such as Undo, New, Open, and Close. While Write is in
front, these System buttons reach the paper and the desk, so the Write panels
hold only the actions that System does not have.

A button presses a key combination or types a phrase. A text button uses up
the latched modifiers, the same as a text key.

A shortcut button shows its keys. In a keypad, a button with a `region` or a
`symbol` shows an icon in place of its keys. A `region` draws a small screen
with the part of the window filled. A Write panel always shows the keys.

The Window keypad (`rectangle.json`) has only Left Half, Center, and Right Half. Its
buttons are `{"type": "window", "place": "left-half" | "right-half" | "center"}`.
The keyboard places the focused window itself, through Accessibility, as
Rectangle does, so it needs no window manager. A second press of a half on a
window that kept the frame of the last press cycles the width through 1/2,
2/3, and 1/3, so the keypad needs no button for a third or two thirds.

`WindowPlacement` holds the pure rules: the target frame and the step of the
cycle, the frame of a window that keeps its own size, the work area, and the
turn between AppKit and Accessibility coordinates. The work area is the
visible frame of the screen with most of the window. While the keyboard
window or a shortcut panel shows on that screen, the bottom of the work area
is their highest top edge. `WindowPlacer` keeps the last press and acts
through the `WindowMoving` port. In the app, `AXWindowMover` reads and writes
`kAXPositionAttribute` and `kAXSizeAttribute` of the focused window of the
front app, or moves the `NSWindow` of the Write paper or desk.
`KeyboardController.perform(_:)` beeps when no window has the focus.

`Shortcut` renders its own hint (`⇧⌘Z`) and its own spoken name ("Shift Command
Z"), so a button never has to repeat itself in JSON.

## Where they live

```
Sources/SeptemberKit/Resources/Panels/
├── text.json              # right of the keys
├── system.json            # left of the keys, after PHRASES
├── rectangle.json         # WINDOW, right of TEXT, places the focused window
├── phrases.json           # the Phrases panel of Talk mode, and PHRASES in Type
├── write.json             # the Write tab on the paper
└── write-documents.json   # the Write tab on the desk
```

`PanelStore.bundled()` loads the keypads and the Write panels, and
`Phrases.bundled()` loads the Phrases panel. The file name is the name of the
panel.

`PanelStore.bundled()` throws if a panel is missing, if a file does not
decode, or if two buttons in a panel have the same id. The app then shows the
error and quits. The buttons of `arrows` count as buttons of the panel for this
check.

## Changing a panel

1. Edit the JSON of the panel:

   ```json
   {
     "title": "System",
     "columns": 3,
     "buttons": [
       { "id": "undo", "label": "Undo",
         "action": { "type": "shortcut", "modifiers": ["command"], "key": "z" } }
     ]
   }
   ```

2. Add a check in `Tests/KitTests/PanelGridTests.swift` if the panel carries
   behaviour worth pinning.

Key names are a single character (`"t"`) or a `VirtualKey` case name
(`"return"`, `"pageDown"`, `"f5"`). Modifier names are `function`, `control`,
`option`, `shift`, and `command`. A letter key is lowercase. For ⇧⌘T, write
`"t"` and put `"shift"` in the modifiers. An unknown modifier or key, an
uppercase letter, an empty sequence, or an unknown action type stops the
decoding with an error. A row of My Panel does not get the checks for the
uppercase letter and the empty sequence.
