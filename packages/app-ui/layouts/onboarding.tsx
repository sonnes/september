import { useMemo, useRef, useState } from "react";

import { Link, Navigate, Outlet, useRouterState } from "@tanstack/react-router";
import { CircleHelp } from "lucide-react";

import { BrandMark, BrandWordmark } from "@september/app-ui/blocks/brand";
import { ApplyAccess } from "@september/app-ui/blocks/access";
import { InputLayer, ScanPauseKey } from "@september/app-ui/blocks/input-layer";
import { HelpGuideContent } from "@september/app-ui/blocks/help-guide";
import { DraftContext } from "@september/app-ui/blocks/onboarding-draft";
import { MAIN_ID, SkipLink, useRouteFocus } from "@september/app-ui/blocks/screen";
import { helpGuide } from "@september/core/rules/help/search";
import { Button } from "@september/ui/components/button";
import {
  Sheet,
  SheetContent,
  SheetDescription,
  SheetHeader,
  SheetTitle,
  SheetTrigger,
} from "@september/ui/components/sheet";
import {
  canReach,
  DEFAULT_DRAFT,
  stepIndex,
  STEPS,
  type OnboardingDraft,
  type StepPath,
} from "@september/core/rules/onboarding";
import { systemName } from "@september/app-ui/services/settings";

const SETUP_GUIDE = helpGuide("set-up-september")!;

export function OnboardingLayout() {
  const [draft, setDraft] = useState<OnboardingDraft>({
    ...DEFAULT_DRAFT,
    name: systemName(),
  });
  const value = useMemo(() => ({ draft, setDraft }), [draft]);
  const pathname = useRouterState({ select: (state) => state.location.pathname });
  const current = stepIndex(pathname);
  const main = useRef<HTMLElement>(null);
  useRouteFocus(pathname, main);

  // A reload keeps the route but drops the draft, so send an unreachable step
  // back to the start.
  if (current > 0 && !canReach(pathname as StepPath, draft)) {
    return <Navigate to="/welcome" replace />;
  }

  return (
    <DraftContext.Provider value={value}>
      <SkipLink />
      {/* The profile of How you choose applies once the person continues. */}
      <ApplyAccess profile={draft.access} />
      <InputLayer profile={draft.access} />
      {/* Below `md` the indigo panel is a bar across the top; from `md` up it
          is the sidebar. DESIGN.md moves the app sidebar at the same width. */}
      <div className="flex h-dvh flex-col gap-2 bg-zinc-100 p-2 md:flex-row dark:bg-zinc-950">
        <aside data-housing className="flex shrink-0 flex-row items-center gap-3 rounded-surface bg-sidebar px-3 py-3 text-sidebar-foreground shadow-sm md:w-72 md:flex-col md:items-stretch md:gap-8 md:overflow-y-auto md:px-6 md:py-8">
          <div className="flex shrink-0 items-center gap-2">
            <BrandMark
              alt="September"
              size={40}
              className="size-10 rounded-[11px]"
            />
            {/* The bar spends its width on the steps, so the wordmark waits
                for a screen that can hold both. The mark still names us. */}
            <BrandWordmark
              tone="inverse"
              aria-hidden="true"
              className="hidden text-xl sm:block"
            />
          </div>

          {/* The heading of the screen is the title of the step, so a narrow
              screen without this panel still has one. */}
          <div className="hidden md:block">
            <p className="text-2xl leading-tight font-bold">
              Set up without the hard parts.
            </p>
            <p className="mt-2 text-sm leading-relaxed font-medium text-sidebar-foreground">
              Recommended choices are ready. You can connect extra services
              later.
            </p>
          </div>

          <ProgressNav current={current} draft={draft} />

          <ScanPauseKey className="md:mt-auto" />
          <Sheet>
            <SheetTrigger asChild>
              <Button
                type="button"
                variant="ghost"
                aria-label="Help"
                className="min-h-reach min-w-reach shrink-0 justify-center border border-indigo-400 p-0 text-white hover:bg-indigo-500 hover:text-white md:mt-auto md:w-full md:justify-start md:px-4"
              >
                <CircleHelp aria-hidden="true" />
                <span className="hidden md:inline">Help</span>
              </Button>
            </SheetTrigger>
            <SheetContent className="w-full overflow-y-auto sm:max-w-2xl">
              <SheetHeader>
                <SheetTitle className="sr-only">{SETUP_GUIDE.title}</SheetTitle>
                <SheetDescription className="sr-only">
                  {SETUP_GUIDE.summary}
                </SheetDescription>
              </SheetHeader>
              <div className="px-4 pb-6">
                <HelpGuideContent guide={SETUP_GUIDE} />
              </div>
            </SheetContent>
          </Sheet>
        </aside>

        <main
          ref={main}
          id={MAIN_ID}
          tabIndex={-1}
          className="bg-card flex min-h-0 min-w-0 flex-1 flex-col overflow-y-auto rounded-surface px-4 py-6 shadow-sm outline-hidden md:px-10 md:py-8"
        >
          <Outlet />
        </main>
      </div>
    </DraftContext.Provider>
  );
}

const STEP_CLASS =
  "flex min-h-reach min-w-reach items-center justify-center gap-3 rounded-full p-1.5 md:justify-start md:rounded-md md:p-0";

function ProgressNav({
  current,
  draft,
}: {
  current: number;
  draft: OnboardingDraft;
}) {
  const steps = STEPS;

  return (
    // One list in both shapes, so a screen reader never hears the run twice:
    // it lies on its side in the bar and stands up in the sidebar.
    // The padding inside the scroll edge keeps the focus ring of a step
    // whole, and the margin gives the space back to the bar.
    <nav
      aria-label="Onboarding progress"
      data-scan-group
      className="-m-[7px] min-w-0 flex-1 overflow-x-auto p-[7px] md:flex-none md:overflow-visible"
    >
      <ol className="flex min-w-max flex-row items-center justify-between gap-0.5 sm:justify-start md:flex-col md:items-stretch md:gap-0">
        {steps.map((step, index) => {
          const completed = current > index;
          const isCurrent = current === index;
          const isLast = index === steps.length - 1;
          // White on the indigo at full strength for every step. A step to
          // come has a dashed outline, a step that is done a solid circle
          // with a check, and the current step a solid circle with a ring.
          const state = isCurrent
            ? "border-white bg-white text-indigo-700 ring-2 ring-white ring-offset-2 ring-offset-sidebar"
            : completed
              ? "border-white bg-white text-indigo-700"
              : "border-dashed border-white text-sidebar-foreground";

          const marker = (
            <>
              <span
                className={`flex size-8 shrink-0 items-center justify-center rounded-full border text-sm font-bold ${state}`}
              >
                {completed ? "✓" : index + 1}
              </span>
              {/* The bar has no room for five words, and the step title is
                  already the heading beside it. Below `md` only a screen
                  reader reads the label. */}
              <span
                className={`sr-only text-sm text-sidebar-foreground md:not-sr-only ${isCurrent ? "font-bold" : "font-medium"}`}
              >
                {step.label}
              </span>
              {completed ? <span className="sr-only">, completed</span> : null}
            </>
          );

          return (
            <li
              key={step.path}
              className="flex min-w-0 flex-row items-center gap-0.5 md:flex-col md:items-stretch md:gap-0"
            >
              {/* The padding below `md` is the touch target the bare 32px
                  circle does not give on a phone. The name of the link is
                  the words it shows, so a voice user can say them. The
                  current step is not a link, because a link to the open
                  page marks itself as the current page, not the step. */}
              {isCurrent ? (
                <span aria-current="step" className={STEP_CLASS}>
                  {marker}
                </span>
              ) : (
                <Link
                  to={step.path}
                  disabled={!canReach(step.path, draft)}
                  className={`focus-attention ${STEP_CLASS} aria-disabled:cursor-default`}
                >
                  {marker}
                </Link>
              )}
              {!isLast && (
                <span
                  aria-hidden="true"
                  className={`hidden h-px w-3 shrink sm:block md:ml-4 md:h-6 md:w-px md:shrink-0 ${completed ? "bg-indigo-200" : "bg-indigo-400"}`}
                />
              )}
            </li>
          );
        })}
      </ol>
    </nav>
  );
}
