---
title: Space-first navigation
description: A space is the navigation unit for Talk, Notes, Agent, phrases, and the remembered mode.
package: desktop, web
---

# Space-first navigation

A user first selects a space. Then the user works in Talk, Notes, or Agent inside that space.

The desktop and web apps use these routes:

```text
/spaces
/spaces/$slug/talk
/spaces/$slug/agent
/spaces/$slug/notes
/spaces/$slug/notes/$noteSlug
```

The route slug comes from the space title. The app resolves the slug against the loaded spaces.

## Remembered mode

Each space remembers its last mode by space id, so the mode stays after a
rename. The space list opens Talk, Notes,
or Agent from this saved value.

The setting name is `space-modes`. SQLite stores it on desktop. The `settings` IndexedDB store keeps it on the web.

## New space

A new space has no route of its own. The press makes the space and opens it in
Talk. Talk shows a prompt to tell September what the space is for, and the
prompt does not block the composer.

The end of setup opens Talk too. A person with no space gets a first space,
`Everyday` (`FIRST_SPACE_TITLE`), with the starter phrases. A person with
spaces gets Talk of the space that changed last.

A space with no description and an empty Agent transcript has still to be set
up. Its Agent asks what it is for, with the same composer and suggestion stripe
as Talk, and its first turn writes the title, the context, and the first
phrases. Those calls run only when the user connected a writing service.

A title is an address, so that first turn moves the space. The space screens
resolve a slug through `spaceForSlug` and follow the rename, rather than
treating the space as gone.

## Space screen

The dock has two navigation landmarks. Spaces holds one key for each space and
the New space key. Space mode holds Talk, Notes, and Agent. Each mode is a page
of the space, so the switch is a `nav`. The open space and the
open mode have `aria-current="page"`, and the open space shows a dot.

If the space keys do not fit, their row is `inert`, and one Switch space key
takes its place. On a narrow screen, the mode switch wraps to a second line, so
the space keys keep at least 10rem.

The right rail has Phrases and Voice tabs, and all three modes carry it. It expands to a 320px panel on large screens.
Below 48rem on web, the two rail keys sit at the end of the screen header, and
a key opens its tab as a sheet from the bottom. The screen keeps its full width
and height.
In the desktop panel, the rail shows only when the panel is 900 points wide or
more. At a smaller width, Phrases and Voice open as sheets.

The `panel-open` setting stores the active tab and open state. The desktop and web apps use the same panel rules.

## Desktop panel

The desktop app has one window, the floating panel. Every space route opens in
the panel: `/spaces`, and Talk, Notes, and Agent of one space.

The panel header takes the place of the dock. On a space-mode path, its space
button opens a space switcher, and its mode switch moves between Talk, Notes,
and Agent. The switcher opens the chosen space in the current mode. Its All
spaces row opens `/spaces`. On `/spaces`, the header shows Back and the title
Spaces. Back goes to the last space-mode path.

The panel keeps its last path in the `lastPath` setting. `openingPath` reopens
a saved space-mode path while its space exists, and a saved app page that the
platform has. Else it opens Talk of the space that changed last. With no
spaces, it opens the first page. See [the floating panel](desktop-floating-panel.md).
