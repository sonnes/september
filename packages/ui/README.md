# September UI

This package owns the design tokens and generic React primitives used by the
web and desktop applications. The components follow the shadcn/ui patterns and
import Radix primitives from the `radix-ui` package where a control needs
headless behavior.

Import a component through its explicit subpath:

```tsx
import { Button } from "@september/ui/components/button";
import { Card, CardContent } from "@september/ui/components/card";
```

The package root exports `cn` and `useIsMobile`.

Each app's CSS entry point imports the shared theme and scans this package and
`packages/app-ui`. The paths are relative to the CSS file. The desktop entry
point is:

```css
@import "@september/ui/theme.css";
@source "../../../packages/ui";
@source "../../../packages/app-ui";
```

`Switch` is 32 by 56px, with its thumb 2px from each edge, and the thumb
shows a check when the switch is on. Put it in a row with a `Label` that names
it, so the whole row of 48px turns it on and off.

`theme.css` owns the fonts, semantic colors, dark tokens, scrollbar treatment,
and the `control`, `chip`, and `surface` radius roles from `DESIGN.md`. It also
owns the reach tokens: `--reach-target`, `--reach-gap`, `--reach-word`, and
`--reach-scale`. Every text role grows with `--reach-scale`. No text role is
smaller than 14px.

`--destructive` is the red of a fill. `--destructive-text`, the
`text-destructive-text` utility, is the red of words and lines: red-600 in
light and red-400 in dark, so it passes 4.5:1 on the dark card.

The icon rail of `Sidebar` is the reach target and 4px wide, 52px at the
smallest, so the rail keys of Switch and Eyes fit it.

`--spacing-reach` is `--reach-target`, 48px at the smallest. It gives the
`min-h-reach`, `min-w-reach`, and `size-reach` utilities. `Button`, `Input`,
the menu rows, and the close key of `Sheet` and `Dialog` use them.

`cn` knows the radius roles, `reach`, and `text-title`, so a later role
replaces an earlier one.

A focusable primitive shows focus with the `focus-attention` class: a 2px ink
outline inside a 5px amber ring. A menu item uses
`focus-attention-inset`, which draws the same focus inside its edge. A disabled
key uses `key-disabled`, so it loses its fill and gets a dotted border.

`theme.css` also styles the answers of the access layer. A key under a dwell
fills with amber from the bottom, with ink marks at the fill level. The fill
is the `::before` of the key and the marks are its `::after`; the input layer
moves both with one transform animation each. The scan
band is an amber fill with an ink line, or an amber ring alone on an element
marked `data-housing`. A key that the scan is on is amber. An accepted press
squeezes the key and shows an indigo check, or two rings with reduced motion.
`[data-contrast='high']` sets every line and every quiet word to the full ink.
`[data-motion='reduced']` stops every animation, the same as
`prefers-reduced-motion`. A disabled key on the stage of Present uses
`key-disabled-on-stage`, which reads `--stage-ink` and `--stage-line` from the
key.

A `Slider` with one thumb gives its `aria-label` or `aria-labelledby` to the
thumb.

Three attributes mark popups and controls for the access layer. Dialog and
sheet content has `data-modal`. Menu content has `data-menu`. The
sidebar rail has `data-pointer-only`, because only a pointer uses it.

Every `Sidebar` menu row is 48px. The rows use
`focus-attention-inset`, because the sidebar clips a ring outside a row. The
current row shows a bar at its start edge. `SidebarTrigger` is named Menu and
has `aria-expanded`. `SidebarRail` is a pointer strip only: it has
`aria-hidden` and is not in the tab order, because `SidebarTrigger` does the
same thing. On a phone, the sidebar sheet is named Menu and keeps its close
key.

The `warning` tone of `Callout` is zinc with a warning icon, because
amber marks attention only.

Run the type check and the tests from the repository root:

```sh
pnpm --filter @september/ui build
pnpm --filter @september/ui test
```
