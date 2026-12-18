import { useId, useMemo, useState, type ReactNode } from "react";
import { useNavigate } from "@tanstack/react-router";
import {
  ChevronDown,
  ChevronLeft,
  Ellipsis,
  LayoutList,
  MessageSquareQuote,
  Plus,
  Search,
} from "lucide-react";

import { cn } from "@september/ui";
import { Input } from "@september/ui/components/input";
import { Label } from "@september/ui/components/label";
import { Separator } from "@september/ui/components/separator";
import {
  Sheet,
  SheetContent,
  SheetTitle,
} from "@september/ui/components/sheet";

import { APP_NAV } from "@september/app-ui/navigation";

import { Phrases } from "@september/app-ui/blocks/phrase-panel";
import { SpeechSettings } from "@september/app-ui/blocks/speech-settings";
import { useActiveEditor, usePanel } from "@september/app-ui/blocks/chrome";
import { ScanPauseKey } from "@september/app-ui/blocks/input-layer";
import { shownModes, spaceParams, useNewSpace } from "@september/app-ui/blocks/space-routes";
import { SpaceTitle } from "@september/app-ui/blocks/space-title";
import { DeleteSpaceDialog } from "@september/app-ui/blocks/delete-space-dialog";
import type { Space, SpaceMode } from "@september/core/rules/records";
import { ariaShortcut, KEYMAP, keyLabel, type Binding } from "@september/core/rules/keymap";
import { byRecent, filterSpaces, timeAgo } from "@september/core/rules/spaces";

/** The sheets and dialogs that open over the panel. */
export type PanelSheet =
  | "spaces"
  | "more"
  | "phrases"
  | "voice"
  | "rename"
  | "delete";

const ring = "focus-attention";

/** A page in the panel that is not a space: its title, and the way back. */
export interface PanelPage {
  title: string;
  /** Goes to the space path that was open last, or to the list of spaces. */
  onBack: () => void;
}

/**
 * The header of the floating panel. It is indigo, so the panel reads as
 * September beside any app.
 *
 * In a space, it holds the space button, the Talk, Notes, and Agent switch,
 * and the More key. On a page, such as Settings, it holds Back, the title of
 * the page, and the More key. More opens the More sheet.
 */
export function PanelHeader({
  space,
  mode,
  page,
  onSheet,
}: {
  /** The space on the screen, or nothing when the panel shows no space. */
  space: Space | undefined;
  mode: SpaceMode;
  /** The page on the screen, or null on a space path. */
  page: PanelPage | null;
  onSheet: (sheet: PanelSheet) => void;
}) {
  const navigate = useNavigate();
  const panel = usePanel();
  const shown = shownModes();

  return (
    // The header is the title bar of the desktop window: a press on its free
    // space drags the window, and the left inset keeps clear of the window
    // buttons, which macOS draws over it.
    // One scan group. The scan band on the indigo is a ring alone. Under
    // 460 points, the space key shows only the initial of the space.
    <header
      data-tauri-drag-region
      data-scan-group
      data-housing
      className="@container/header bg-sidebar text-sidebar-foreground flex min-h-16 shrink-0 items-center gap-2 py-1.5 pr-2.5 pl-21"
    >
      {page ? (
        <>
          <button
            type="button"
            onClick={page.onBack}
            className={cn(
              "bg-sidebar-primary flex min-h-reach shrink-0 items-center gap-1 rounded-control pr-3 pl-2 text-sm font-semibold",
              ring,
            )}
          >
            <ChevronLeft className="size-4 shrink-0" aria-hidden />
            Back
          </button>
          <span
            data-tauri-drag-region
            className="min-w-0 flex-1 truncate text-center text-base font-semibold"
          >
            {page.title}
          </span>
        </>
      ) : (
        <>
          {/* The name is the words on the key, then what the key does. */}
          <button
            type="button"
            aria-haspopup="dialog"
            onClick={() => onSheet("spaces")}
            className={cn(
              "bg-sidebar-primary flex min-h-reach max-w-56 min-w-reach shrink-0 items-center gap-2 rounded-control pr-3 pl-2.5 text-sm font-semibold whitespace-nowrap @min-[23rem]/header:shrink",
              "@max-[23rem]/header:w-reach @max-[23rem]/header:justify-center @max-[23rem]/header:px-0",
              ring,
            )}
          >
            {space ? <Initial title={space.title} /> : null}
            <span className="truncate @max-[23rem]/header:sr-only">
              {space?.title ?? "Spaces"}
            </span>
            <span className="sr-only">, switch space</span>
            <ChevronDown
              className="size-4 shrink-0 @max-[23rem]/header:hidden"
              aria-hidden
            />
          </button>

          {space ? (
            // Each mode is another page of the space, so the switch is
            // navigation, and the open mode is the current page.
            <nav
              aria-label="Space mode"
              className="bg-sidebar-primary flex min-h-reach min-w-40 flex-1 rounded-control"
            >
              {shown.map(({ key, label }) => (
                <button
                  key={key}
                  type="button"
                  aria-current={key === mode ? "page" : undefined}
                  onClick={() => navigate(spaceParams(space, key))}
                  // The whole height of the key takes the press. The pill
                  // inside is inset, as the mock draws it.
                  className={cn(
                    "group min-h-reach min-w-0 flex-1 rounded-control p-1 text-sm font-medium",
                    ring,
                  )}
                >
                  <span
                    className={cn(
                      "grid h-full place-items-center rounded-[calc(var(--radius-control)-0.25rem)] px-2 transition-colors @max-[23rem]/header:px-1",
                      key === mode
                        ? "bg-sidebar-foreground text-sidebar-primary font-semibold shadow-sm"
                        : "group-hover:bg-sidebar-border/40",
                    )}
                  >
                    {label}
                  </span>
                </button>
              ))}
            </nav>
          ) : (
            <span className="flex-1" />
          )}
        </>
      )}

      {/* In the regular tier, saved phrases are one press away. The wide
          tier shows them in the rail, and a compact panel has no room. */}
      {space && !page && panel?.tier === "regular" ? (
        <button
          type="button"
          aria-haspopup="dialog"
          aria-keyshortcuts={ariaShortcut(KEYMAP.phrases)}
          onClick={() => onSheet("phrases")}
          className={cn(
            "hover:bg-sidebar-primary flex min-h-reach shrink-0 items-center gap-1.5 rounded-control px-3 text-sm font-semibold transition-colors",
            ring,
          )}
        >
          <MessageSquareQuote className="size-4 shrink-0" aria-hidden />
          Phrases
        </button>
      ) : null}

      {/* A narrow panel has no room for the pause key here. The shell puts
          it under the header instead. */}
      {panel?.tier === "compact" ? null : <ScanPauseKey />}
      <button
        type="button"
        aria-label="More"
        aria-haspopup="dialog"
        onClick={() => onSheet("more")}
        className={cn(
          "hover:bg-sidebar-primary grid size-reach shrink-0 place-items-center rounded-control transition-colors",
          ring,
        )}
      >
        <Ellipsis className="size-5" aria-hidden />
      </button>
    </header>
  );
}

/**
 * The rows of the More sheet: the space, the composer, and the pages of the
 * app. The sheet reads the composer as it opens, so it lists only what works
 * now. Each row is a key of the reach target.
 */
function MoreRows({
  space,
  onSheet,
  onPanelTab,
  afterClose,
}: {
  space: Space | undefined;
  onSheet: (sheet: PanelSheet | null) => void;
  onPanelTab: (tab: "phrases" | "voice") => void;
  /** Runs once the sheet has closed and given the focus back. */
  afterClose: (then: () => void) => void;
}) {
  const navigate = useNavigate();
  const panel = usePanel();
  const composer = useActiveEditor().current;
  const close = () => onSheet(null);

  return (
    <div className="flex flex-col gap-1">
      {space ? (
        <>
          <MoreRow
            binding={KEYMAP.phrases}
            onSelect={() => {
              close();
              onPanelTab("phrases");
            }}
          >
            Phrases
          </MoreRow>
          <MoreRow
            binding={KEYMAP.voice}
            onSelect={() => {
              close();
              onPanelTab("voice");
            }}
          >
            Voice controls
          </MoreRow>
        </>
      ) : null}
      {composer?.speaks ? (
        <MoreRow
          binding={KEYMAP.output}
          onSelect={() => {
            afterClose(() => panel?.setOutputOpen(true));
            close();
          }}
        >
          Sound output
        </MoreRow>
      ) : null}
      {composer?.clear && panel?.tier === "compact" ? (
        <MoreRow
          binding={KEYMAP.clear}
          disabled={!composer.draft}
          onSelect={() => {
            composer.clear?.();
            close();
          }}
        >
          Clear the draft
        </MoreRow>
      ) : null}
      {space ? (
        <>
          <Separator className="my-1" />
          <MoreRow onSelect={() => onSheet("rename")}>Rename space</MoreRow>
          <MoreRow destructive onSelect={() => onSheet("delete")}>
            Delete space
          </MoreRow>
        </>
      ) : null}
      <Separator className="my-1" />
      {APP_NAV.map((item) => (
        <MoreRow
          key={item.path}
          binding={item.path === "/help" ? KEYMAP.help : undefined}
          onSelect={() => {
            close();
            void navigate({ to: item.path });
          }}
        >
          {item.title}
        </MoreRow>
      ))}
    </div>
  );
}

function MoreRow({
  binding,
  destructive,
  disabled,
  onSelect,
  children,
}: {
  binding?: Binding;
  destructive?: boolean;
  disabled?: boolean;
  onSelect: () => void;
  children: ReactNode;
}) {
  return (
    // A row that does nothing now keeps the focus, so a switch user keeps
    // their place in the scan.
    <button
      type="button"
      aria-disabled={disabled || undefined}
      aria-keyshortcuts={binding && ariaShortcut(binding)}
      onClick={() => {
        if (!disabled) onSelect();
      }}
      className={cn(
        "focus-attention-inset key-disabled hover:bg-muted flex min-h-reach w-full items-center gap-3 rounded-control px-3 text-left text-base font-medium transition-colors",
        destructive && "text-destructive-text",
      )}
    >
      <span className="flex-1">{children}</span>
      {binding ? (
        <kbd aria-hidden className="text-muted-foreground font-sans text-sm">
          {keyLabel(binding)}
        </kbd>
      ) : null}
    </button>
  );
}

/** The first letter of a space, as its mark. */
function Initial({ title, list }: { title?: string; list?: boolean }) {
  return (
    <span
      aria-hidden
      className={cn(
        "grid shrink-0 place-items-center font-bold",
        list
          ? "bg-accent text-accent-foreground size-8 rounded-control text-sm"
          : "bg-sidebar-foreground text-sidebar-primary size-6 rounded-control text-xs",
      )}
    >
      {(title ?? "").trim().charAt(0).toUpperCase() || "?"}
    </span>
  );
}

/**
 * The sheets of the panel. Each opens below the header, and Escape closes it.
 */
export function PanelSheets({
  sheet,
  onSheet,
  onPanelTab,
  space,
  spaces,
  mode,
}: {
  sheet: PanelSheet | null;
  onSheet: (sheet: PanelSheet | null) => void;
  /** Opens Phrases or Voice: a sheet, or the right rail in the wide tier. */
  onPanelTab: (tab: "phrases" | "voice") => void;
  space: Space | undefined;
  spaces: Space[];
  mode: SpaceMode;
}) {
  const navigate = useNavigate();
  const editor = useActiveEditor();
  const close = () => onSheet(null);
  const [afterMore, setAfterMore] = useState<{ then: () => void } | null>(null);

  return (
    <>
      <PanelSheet open={sheet === "spaces"} onClose={close} title="Spaces">
        <SpaceSwitcher
          spaces={spaces}
          current={space}
          onOpen={(chosen) => {
            close();
            void navigate(spaceParams(chosen, mode));
          }}
          onCreated={close}
          onAllSpaces={() => {
            close();
            void navigate({ to: "/spaces" });
          }}
        />
      </PanelSheet>

      <PanelSheet
        open={sheet === "more"}
        onClose={close}
        onClosed={() => {
          afterMore?.then();
          setAfterMore(null);
        }}
        title="More"
      >
        <MoreRows
          space={space}
          onSheet={onSheet}
          onPanelTab={onPanelTab}
          afterClose={(then) => setAfterMore({ then })}
        />
      </PanelSheet>

      {space ? (
        <>
          <PanelSheet
            open={sheet === "phrases"}
            onClose={close}
            title={`Phrases of ${space.title}`}
          >
            <Phrases
              spaceId={space.id}
              onInsert={(text) => editor.current?.insert(text)}
            />
          </PanelSheet>

          <PanelSheet
            open={sheet === "voice"}
            onClose={close}
            title="Voice controls"
          >
            <SpeechSettings />
          </PanelSheet>

          <PanelSheet
            open={sheet === "rename"}
            onClose={close}
            title="Rename space"
          >
            <SpaceTitle space={space} mode={mode} labelled />
          </PanelSheet>

          <DeleteSpaceDialog
            space={sheet === "delete" ? space : null}
            onClose={close}
            onDeleted={() => void navigate({ to: "/" })}
          />
        </>
      ) : null}
    </>
  );
}

export function PanelSheet({
  open,
  onClose,
  onClosed,
  title,
  children,
}: {
  open: boolean;
  onClose: () => void;
  /** Runs after the sheet has closed and the focus is back. */
  onClosed?: () => void;
  title: string;
  children: ReactNode;
}) {
  return (
    <Sheet open={open} onOpenChange={(next) => !next && onClose()}>
      <SheetContent
        onCloseAutoFocus={onClosed}
        side="top"
        aria-describedby={undefined}
        // Below the header (which grows with --reach-target), inset as a card.
        className="rounded-surface inset-x-2 top-[calc(max(4rem,var(--reach-target)+0.75rem)+0.5rem)] max-h-[calc(100svh-max(4rem,var(--reach-target)+0.75rem)-1rem)] gap-3 overflow-y-auto border p-4"
      >
        <SheetTitle className="text-title flex min-h-10 items-center pr-14">
          {title}
        </SheetTitle>
        {children}
      </SheetContent>
    </Sheet>
  );
}

/**
 * The spaces, the most recent first, with a search field, All spaces, and New
 * space. While it is open, the digits 1 to 9 open the space in that row. In
 * the search field a digit is a letter of the search, so there Command or
 * Control and the digit open the row.
 */
export function SpaceSwitcher({
  spaces,
  current,
  onOpen,
  onCreated,
  onAllSpaces,
}: {
  spaces: Space[];
  current: Space | undefined;
  onOpen: (space: Space) => void;
  onCreated: () => void;
  /** Opens the list of spaces. */
  onAllSpaces: () => void;
}) {
  const [search, setSearch] = useState("");
  const searchId = useId();
  const newSpace = useNewSpace();
  const shown = useMemo(
    () =>
      byRecent(filterSpaces(spaces, search)),
    [spaces, search],
  );

  return (
    <div
      className="flex flex-col gap-2"
      onKeyDown={(event) => {
        if (event.altKey || !/^[1-9]$/.test(event.key)) return;
        const typing = event.target instanceof HTMLInputElement;
        const modified = event.metaKey || event.ctrlKey;
        if (typing ? !modified : modified) return;
        const chosen = shown[Number(event.key) - 1];
        if (!chosen) return;
        event.preventDefault();
        onOpen(chosen);
      }}
    >
      <div className="flex flex-col gap-1.5">
        <Label htmlFor={searchId}>Find a space</Label>
        <div className="relative">
          <Search
            aria-hidden
            className="text-muted-foreground pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2"
          />
          <Input
            id={searchId}
            type="search"
            autoFocus
            value={search}
            onChange={(event) => setSearch(event.target.value)}
            className="pl-9"
          />
        </div>
      </div>

      <ul className="flex flex-col gap-0.5">
        {shown.map((space, at) => (
          <li key={space.id}>
            {/* The name is the words of the row. The initial and the digit
                are hidden from it. */}
            <button
              type="button"
              aria-current={space.id === current?.id ? "true" : undefined}
              onClick={() => onOpen(space)}
              className={cn(
                "focus-attention-inset hover:bg-muted flex min-h-[max(3.25rem,var(--reach-target))] w-full items-center gap-3 rounded-control px-2 text-left",
                space.id === current?.id && "bg-accent/60",
              )}
            >
              <Initial title={space.title} list />
              <span className="min-w-0 flex-1">
                <span className="block truncate text-base font-semibold">
                  {space.title}
                </span>
                <span className="text-muted-foreground block text-xs">
                  {timeAgo(space.updated_at)}
                </span>
              </span>
              {at < 9 ? (
                <span
                  aria-hidden
                  className="text-muted-foreground text-xs font-semibold"
                >
                  {at + 1}
                </span>
              ) : null}
            </button>
          </li>
        ))}
      </ul>
      {shown.length === 0 ? (
        <p className="text-muted-foreground px-2 text-sm">
          No title holds those words.
        </p>
      ) : null}

      <button
        type="button"
        onClick={onAllSpaces}
        className="focus-attention-inset hover:bg-muted flex min-h-[max(3.25rem,var(--reach-target))] items-center gap-3 rounded-control px-2 text-base font-semibold"
      >
        <span
          aria-hidden
          className="bg-accent text-accent-foreground grid size-8 place-items-center rounded-control"
        >
          <LayoutList className="size-4" />
        </span>
        All spaces
      </button>

      <button
        type="button"
        // The switcher stays open until the space opens, so a failure shows
        // its reason here.
        onClick={() =>
          void newSpace.create().then((made) => made && onCreated())
        }
        aria-disabled={newSpace.pending}
        className="text-brand focus-attention-inset hover:bg-muted flex min-h-[max(3.25rem,var(--reach-target))] items-center gap-3 rounded-control px-2 text-base font-semibold aria-disabled:opacity-50"
      >
        <span
          aria-hidden
          className="bg-primary text-primary-foreground grid size-8 place-items-center rounded-control"
        >
          <Plus className="size-4" />
        </span>
        New space
      </button>
      {newSpace.error ? (
        <p role="alert" className="text-destructive-text px-2 text-sm">
          {newSpace.error.message}
        </p>
      ) : null}
    </div>
  );
}
