import type { ReactNode } from "react";
import {
  createRootRoute,
  createRoute,
  lazyRouteComponent,
  redirect,
  type RouteComponent,
} from "@tanstack/react-router";

import { APP_NAV } from "@september/app-ui/navigation";
import { platform } from "@platform/adapter";
import { TalkScreen } from "@september/app-ui/pages/talk";
import { currentSetup } from "@september/app-ui/services/settings";
import { isHelpGuideSlug } from "@september/core/rules/help/slugs";
import {
  capabilityPaths,
  SETTINGS_SECTIONS,
  type AppPath,
  type PlatformPath,
  type SettingsPath,
} from "@september/core/rules/navigation";
import { isSetupDone, STEPS, type StepPath } from "@september/core/rules/onboarding";

export interface AppRoutes {
  /** The layout around Help and the app pages. */
  shell: RouteComponent;
  /** What `/` does on this platform: a page, or a redirect. */
  home: { component: RouteComponent } | { beforeLoad: () => Promise<never> };
  /** Pages outside the shell that need no setup. */
  publicPages?: Record<string, RouteComponent>;
  /** The pages that only this platform has, by their path. */
  pages?: Partial<Record<AppPath | PlatformPath, RouteComponent>>;
  /** The Settings sections that only this platform has. */
  sections?: Partial<Record<SettingsPath, RouteComponent>>;
  /**
   * Resolves once the settings are read. The setup steps and the app pages
   * wait for it, so a platform can draw its public pages before it reads them.
   */
  settingsReady?: () => Promise<void>;
}

/** Throws when the capabilities of the platform name other pages than the app gives. */
function checkPages(given: string[]): void {
  const offered = capabilityPaths(platform.capabilities).sort();
  const sorted = [...given].sort();
  if (offered.join() === sorted.join()) return;
  throw new Error(
    `The platform capabilities offer ${offered.join(", ") || "no extra pages"}, but the app gives ${sorted.join(", ") || "none"}.`,
  );
}

const finished = () => isSetupDone(currentSetup());

// Talk is the screen the app opens on, so it is in the first bundle. Every
// other screen loads when a route first needs it.
const OnboardingLayout = lazyRouteComponent(
  () => import("@september/app-ui/layouts/onboarding"),
  "OnboardingLayout",
);
const SettingsLayout = lazyRouteComponent(
  () => import("@september/app-ui/layouts/settings"),
  "SettingsLayout",
);
const steps = () => import("@september/app-ui/pages/steps");
const AgentScreen = lazyRouteComponent(() => import("@september/app-ui/pages/agent"), "AgentScreen");
const HelpScreen = lazyRouteComponent(() => import("@september/app-ui/pages/help"), "HelpScreen");
const NotesScreen = lazyRouteComponent(() => import("@september/app-ui/pages/notes"), "NotesScreen");
const SpacesScreen = lazyRouteComponent(() => import("@september/app-ui/pages/spaces"), "SpacesScreen");
const VoiceScreen = lazyRouteComponent(() => import("@september/app-ui/pages/voice"), "VoiceScreen");

const STEP_PAGES: Record<StepPath, RouteComponent> = {
  "/welcome": lazyRouteComponent(steps, "WelcomeStep"),
  "/choose": lazyRouteComponent(steps, "ChooseStep"),
  "/profile": lazyRouteComponent(steps, "ProfileStep"),
  "/connect": lazyRouteComponent(steps, "ConnectStep"),
};

/** The Settings sections that every platform has, by their path. */
const SECTION_PAGES: Record<string, RouteComponent> = {
  "/settings/access": lazyRouteComponent(
    () => import("@september/app-ui/pages/settings-access"),
    "AccessSettings",
  ),
  "/settings/writing": lazyRouteComponent(
    () => import("@september/app-ui/pages/settings-writing"),
    "WritingSettings",
  ),
  "/settings/usage": lazyRouteComponent(() => import("@september/app-ui/pages/usage"), "UsageSettings"),
  "/settings/data": lazyRouteComponent(
    () => import("@september/app-ui/pages/settings-data"),
    "DataSettings",
  ),
};

/**
 * A route component that reads its own params. It carries the preload of the
 * lazy screen it draws, so the router loads the screen before it draws it.
 */
function withParams(
  screen: Pick<RouteComponent, "preload">,
  component: () => ReactNode,
): RouteComponent {
  return Object.assign(component, { preload: screen.preload });
}

/**
 * The route tree of the app. Setup runs once: an unfinished setup sends an
 * app page to the first step, and a finished one sends a step to the first page.
 */
export function createAppRoutes({
  shell,
  home,
  publicPages = {},
  pages = {},
  sections = {},
  settingsReady = async () => {},
}: AppRoutes) {
  checkPages([...Object.keys(pages), ...Object.keys(sections)]);
  const rootRoute = createRootRoute();

  const setupRoute = createRoute({
    getParentRoute: () => rootRoute,
    id: "setup",
    beforeLoad: async () => {
      await settingsReady();
      if (finished()) throw redirect({ to: APP_NAV[0].path });
    },
    component: OnboardingLayout,
  });

  const shellRoute = createRoute({
    getParentRoute: () => rootRoute,
    id: "shell",
    component: shell,
  });

  const appRoute = createRoute({
    getParentRoute: () => shellRoute,
    id: "app",
    beforeLoad: async () => {
      await settingsReady();
      if (!finished()) throw redirect({ to: STEPS[0].path });
    },
  });

  const settingsRoute = createRoute({
    getParentRoute: () => appRoute,
    path: "/settings",
    component: SettingsLayout,
  });

  const page = (path: string, component: RouteComponent) =>
    createRoute({ getParentRoute: () => appRoute, path, component });

  const section = (path: string, component: RouteComponent) =>
    createRoute({
      getParentRoute: () => settingsRoute,
      path: path.slice("/settings".length),
      component,
    });

  const talkRoute = createRoute({
    getParentRoute: () => appRoute,
    path: "/spaces/$slug/talk",
    component: function Talk() {
      return <TalkScreen slug={talkRoute.useParams().slug} />;
    },
  });

  const agentRoute = createRoute({
    getParentRoute: () => appRoute,
    path: "/spaces/$slug/agent",
    component: withParams(AgentScreen, function Agent() {
      return <AgentScreen slug={agentRoute.useParams().slug} />;
    }),
  });

  const notesRoute = createRoute({
    getParentRoute: () => appRoute,
    path: "/spaces/$slug/notes",
    component: withParams(NotesScreen, function Notes() {
      return <NotesScreen slug={notesRoute.useParams().slug} />;
    }),
  });

  const noteRoute = createRoute({
    getParentRoute: () => appRoute,
    path: "/spaces/$slug/notes/$noteSlug",
    component: withParams(NotesScreen, function Note() {
      const { slug, noteSlug } = noteRoute.useParams();
      return <NotesScreen slug={slug} noteSlug={noteSlug} />;
    }),
  });

  // Settings itself shows its first section. A redirect here would change
  // the address while the last screen still shows, and the focus would land
  // on that screen.
  const settingsIndexRoute = section("/settings/", SECTION_PAGES[SETTINGS_SECTIONS[0].path]);

  const helpGuideRoute = createRoute({
    getParentRoute: () => shellRoute,
    path: "/help/$guideSlug",
    beforeLoad: ({ params }) => {
      if (!isHelpGuideSlug(params.guideSlug)) throw redirect({ to: "/help" });
    },
    component: withParams(HelpScreen, function HelpGuide() {
      return <HelpScreen guideSlug={helpGuideRoute.useParams().guideSlug} />;
    }),
  });

  return rootRoute.addChildren([
    createRoute({ getParentRoute: () => rootRoute, path: "/", ...home }),
    ...Object.entries(publicPages).map(([path, component]) =>
      createRoute({ getParentRoute: () => rootRoute, path, component }),
    ),
    setupRoute.addChildren(
      STEPS.map(({ path }) =>
        createRoute({ getParentRoute: () => setupRoute, path, component: STEP_PAGES[path] }),
      ),
    ),
    shellRoute.addChildren([
      createRoute({ getParentRoute: () => shellRoute, path: "/help", component: HelpScreen }),
      helpGuideRoute,
      appRoute.addChildren([
        page("/spaces", SpacesScreen),
        talkRoute,
        agentRoute,
        notesRoute,
        noteRoute,
        page("/voice", VoiceScreen),
        ...Object.entries(pages).map(([path, component]) => page(path, component)),
        settingsRoute.addChildren([
          settingsIndexRoute,
          ...Object.entries({ ...SECTION_PAGES, ...sections }).map(([path, component]) =>
            section(path, component),
          ),
        ]),
      ]),
    ]),
  ]);
}
