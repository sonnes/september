/**
 * The settings that both apps keep, held in memory after one read.
 *
 * `loadSettings` reads them once, before the first screen. A screen then
 * reads a value at once. A change with `set` goes to the store first and to
 * the memory after the write succeeds. A change with `keep` shows at once.
 */

import { useSyncExternalStore } from "react";

import type { QueryClient } from "@tanstack/react-query";

import { platform } from "@platform/adapter";
import {
  DEFAULT_ANSWERS,
  savedSetupFrom,
  speechFromOlderSetup,
  type OnboardingDraft,
  type SavedSetup,
  type SetupAnswers,
} from "@september/core/rules/onboarding";
import { panelStateFrom, type PanelState } from "@september/core/rules/panel";
import { presentSettings, type PresentSettings } from "@september/core/rules/present/settings";
import { LOCAL_USER, SETTINGS } from "@september/core/rules/settings";
import { spaceModesById, type SpaceModes } from "@september/core/rules/spaces";

import { spacesQuery } from "./data";

import type { SpeechSettings } from "@september/core/rules/voice";

export interface Setting<T> {
  /** The key of the setting in the store. */
  readonly key: string;
  get(): T;
  /** Writes the value. The held value changes only after the write succeeds. */
  set(value: T): Promise<void>;
  /**
   * Holds the value at once and writes it, for a caller that does not wait.
   * A failed write is logged, and the held value stays.
   */
  keep(value: T): void;
  subscribe(listener: () => void): () => void;
  load(): Promise<void>;
  /** Holds a value that the store gave, as `load` would. */
  hold(saved: unknown): void;
}

/** One setting, read once and held. */
export function setting<T>(key: string, from: (saved: unknown) => T): Setting<T> {
  let value = from(null);
  const listeners = new Set<() => void>();
  const show = (next: T) => {
    value = next;
    for (const listener of listeners) listener();
  };
  return {
    key,
    get: () => value,
    async set(next) {
      await platform.store.putSetting(key, next);
      show(next);
    },
    keep(next) {
      show(next);
      platform.store.putSetting(key, next).catch((reason: unknown) =>
        console.error(`September did not keep the setting ${key}.`, reason),
      );
    },
    subscribe(listener) {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
    async load() {
      value = from(await platform.store.getSetting(key));
    },
    hold(saved) {
      value = from(saved);
    },
  };
}

/** The value of a setting, and a new render when it changes. */
export function useSetting<T>(held: Setting<T>): T {
  return useSyncExternalStore(held.subscribe, held.get, held.get);
}

const listOf = (saved: unknown): string[] => (Array.isArray(saved) ? saved : []);
const recordOf = (saved: unknown): SpaceModes =>
  saved && typeof saved === "object" ? (saved as SpaceModes) : {};

export const setup = setting<SavedSetup | null>(SETTINGS.setup, (saved) =>
  savedSetupFrom(saved as SavedSetup | null),
);
export const panel = setting<PanelState>(SETTINGS.panel, panelStateFrom);
export const present = setting<PresentSettings>(SETTINGS.present, presentSettings);
/** The shortcut ideas the user turned down. They never come back. */
export const dismissedIdeas = setting<string[]>(SETTINGS.dismissedIdeas, listOf);
/** The mode each space was left in, by space id. */
export const spaceModes = setting<SpaceModes>(SETTINGS.spaceModes, recordOf);
/** The voices heard lately on the Voice screen, newest first. */
export const heardVoices = setting<string[]>(SETTINGS.heardVoices, listOf);
/** The voice the user chose, or null before the first choice. */
export const savedSpeech = setting<SpeechSettings | null>(
  SETTINGS.speech,
  (saved) => (saved as SpeechSettings | null) ?? null,
);

/** The held settings besides the setup. A failed read keeps the default. */
const withDefaults: Setting<unknown>[] = [
  panel,
  present,
  dismissedIdeas,
  spaceModes,
  heardVoices,
  savedSpeech,
];

let identity = { name: "", userId: LOCAL_USER };

/**
 * Reads every held setting. The bootstrap awaits this once before it renders.
 *
 * A setup that cannot be read stops the start, because a finished user who
 * sees setup again can write over their data. Each other setting that cannot
 * be read takes its default. A store that reads several keys at once reads
 * them all in one batch. `queryClient` holds the spaces when the start lists
 * them, so the first screen does not list them again.
 */
export async function loadSettings(queryClient?: QueryClient): Promise<void> {
  const unread = new Set<Setting<unknown>>();
  const [found, savedSetup] = await Promise.all([
    platform.device.identity(),
    readHeld(unread),
  ]);
  identity = { name: found.name, userId: found.userId ?? LOCAL_USER };
  await keySpaceModesById(queryClient);
  if (!unread.has(savedSpeech)) await keepOlderSetupVoice(savedSetup);
}

const unreadSetting = (reason: unknown) =>
  console.error("September could not read a setting, so it uses the default.", reason);

/**
 * Holds the setup and every setting in `withDefaults`, and gives the raw saved
 * setup. A failed batch falls back to one read for each setting.
 */
async function readHeld(unread: Set<Setting<unknown>>): Promise<unknown> {
  const held = [setup, ...withDefaults] as Setting<unknown>[];
  const batch = await platform.store
    .getSettings?.(held.map((each) => each.key))
    .catch((reason: unknown) => {
      unreadSetting(reason);
      return null;
    });
  if (batch) {
    setup.hold(batch[setup.key] ?? null);
    for (const each of withDefaults) {
      try {
        each.hold(batch[each.key] ?? null);
      } catch (reason) {
        unread.add(each);
        unreadSetting(reason);
      }
    }
    return batch[setup.key] ?? null;
  }

  const [savedSetup] = await Promise.all([
    platform.store.getSetting(setup.key),
    ...withDefaults.map((each) =>
      each.load().catch((reason: unknown) => {
        unread.add(each);
        unreadSetting(reason);
      }),
    ),
  ]);
  setup.hold(savedSetup);
  return savedSetup;
}

/** Moves the voice of a setup saved before setup wrote the speech settings. */
async function keepOlderSetupVoice(savedSetup: unknown): Promise<void> {
  if (savedSpeech.get()) return;
  const speech = speechFromOlderSetup(savedSetup);
  if (speech) await savedSpeech.set(speech);
}

const SPACE_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Moves a setting that keys the modes by slug, from an older app or backup, to
 * space ids. Modes that every key by a space id need no list of the spaces.
 */
async function keySpaceModesById(queryClient?: QueryClient): Promise<void> {
  const modes = spaceModes.get();
  if (Object.keys(modes).every((key) => SPACE_ID.test(key))) return;
  const query = spacesQuery();
  const spaces = await platform.store.listSpaces(currentUserId());
  queryClient?.setQueryData(query.queryKey, spaces);
  const byId = spaceModesById(modes, spaces);
  if (JSON.stringify(byId) !== JSON.stringify(modes)) await spaceModes.set(byId);
}

/** The name the system knows for the person, or nothing. */
export const systemName = (): string => identity.name;

export const currentSetup = (): SavedSetup | null => setup.get();
export const subscribeSetup = setup.subscribe;
export const useSetup = (): SavedSetup | null => useSetting(setup);

/**
 * The owner of every space and every message.
 *
 * Setup freezes the identifier, so a renamed account keeps its spaces.
 */
export function currentUserId(): string {
  return setup.get()?.id ?? identity.userId;
}

let setupWrite: Promise<unknown> = Promise.resolve();

/** Changes some setup answers. Writes run one after the other. */
export function updateSetup(patch: Partial<SetupAnswers>): Promise<SavedSetup> {
  const write = setupWrite.then(async () => {
    const saved: SavedSetup = {
      ...(setup.get() ?? { ...DEFAULT_ANSWERS, id: currentUserId() }),
      ...patch,
    };
    await setup.set(saved);
    return saved;
  });
  setupWrite = write.then(
    () => undefined,
    () => undefined,
  );
  return write;
}

/** Keeps the finished setup. The voice of the draft is in the speech settings. */
export async function saveSetup({ voiceService: _voiceService, ...answers }: OnboardingDraft): Promise<void> {
  await setup.set({ ...answers, id: currentUserId() });
}
