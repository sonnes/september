import { useEffect, useRef, useState } from "react";

import { warnBeforeUnload } from "./browser";

export type SaveState = "saved" | "saving" | "failed";

export interface Autosave<T> {
  value: T;
  state: SaveState;
  /** Shows the value at once and starts a write after a short pause. */
  write: (next: T) => void;
  /** Writes the last value again after a failed write. */
  retry: () => void;
  /** Starts the write that waits for the pause at once. */
  flush: () => void;
  /** The value of the last write, for a callback that runs after a render. */
  current: () => T;
}

/** How long a write of typed words waits for the next key, in milliseconds. */
export const AUTOSAVE_DELAY_MS = 250;

/**
 * Whether two values hold the same fields. A field that is text, such as the
 * words of a long note, compares as text, so a key press does not turn the
 * whole note into JSON.
 */
function same(a: unknown, b: unknown): boolean {
  if (Object.is(a, b)) return true;
  if (!isRecord(a) || !isRecord(b)) return false;
  const keys = Object.keys(a);
  if (keys.length !== Object.keys(b).length) return false;
  return keys.every((key) => {
    const x = a[key];
    const y = b[key];
    if (Object.is(x, y)) return true;
    return typeof x === "object" && typeof y === "object" && JSON.stringify(x) === JSON.stringify(y);
  });
}

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null;

/**
 * A value that saves on each edit, so a person who types slowly never loses
 * words to a save they forgot to press.
 *
 * The field shows each edit at once. With a `delay`, such as
 * `AUTOSAVE_DELAY_MS` for typed words, the write waits for the next edit, so a
 * run of keys is one write of the newest value. A hidden page, a closed
 * editor, or `flush` starts the waiting write at once. Without one, each edit
 * writes at once.
 *
 * Writes run one at a time, in order, and only the newest sets the state. `save` can return the value that the
 * store keeps, for example a note title that the store fills in. A new value
 * of `stored` replaces the field only when no write waits, so another writer,
 * such as the agent, does not lose to an older field. The close warning stays
 * on while a write waits or failed.
 */
export function useAutosave<T>(
  stored: T,
  save: (value: T) => Promise<T | void>,
  delay = 0,
): Autosave<T> {
  const [value, setValue] = useState(stored);
  const [state, setState] = useState<SaveState>("saved");
  const held = useRef(stored);
  const revision = useRef(0);
  const received = useRef(stored);
  const queue = useRef<Promise<unknown>>(Promise.resolve());
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const saving = useRef(save);
  saving.current = save;

  if (state === "saved" && !same(received.current, stored) && !same(held.current, stored)) {
    held.current = stored;
    setValue(stored);
  }
  received.current = stored;

  const start = (next: T) => {
    const version = ++revision.current;
    setState("saving");
    const done = queue.current.then(() => saving.current(next));
    queue.current = done.catch(() => undefined);
    done.then(
      (kept) => {
        if (version !== revision.current) return;
        if (kept !== undefined && !same(kept, held.current)) {
          held.current = kept;
          setValue(kept);
        }
        setState("saved");
      },
      () => {
        if (version === revision.current) setState("failed");
      },
    );
  };

  const flush = () => {
    if (timer.current === null) return;
    clearTimeout(timer.current);
    timer.current = null;
    start(held.current);
  };
  const flushing = useRef(flush);
  flushing.current = flush;

  useEffect(() => {
    const now = () => flushing.current();
    const hidden = () => {
      if (document.visibilityState === "hidden") now();
    };
    window.addEventListener("pagehide", now);
    document.addEventListener("visibilitychange", hidden);
    return () => {
      window.removeEventListener("pagehide", now);
      document.removeEventListener("visibilitychange", hidden);
      now();
    };
  }, []);

  useEffect(() => {
    if (state === "saved") return;
    return warnBeforeUnload();
  }, [state]);

  return {
    value,
    state,
    write: (next) => {
      held.current = next;
      setValue(next);
      if (timer.current !== null) clearTimeout(timer.current);
      timer.current = null;
      if (delay <= 0) {
        start(next);
        return;
      }
      setState("saving");
      timer.current = setTimeout(() => {
        timer.current = null;
        start(held.current);
      }, delay);
    },
    retry: () => start(held.current),
    flush,
    current: () => held.current,
  };
}

/**
 * An autosave whose stored value loads after the first render, such as the
 * unfinished words of a space. The screen does not wait for it: the field
 * starts at `empty`, and the loaded value comes in once, unless the user has
 * already started to write.
 */
export function useLoadedAutosave<T>(
  loaded: T | undefined,
  empty: T,
  save: (value: T) => Promise<T | void>,
  delay = 0,
): Autosave<T> {
  const [stored, setStored] = useState(empty);
  const touched = useRef(false);
  const hydrated = useRef(false);
  useEffect(() => {
    if (loaded === undefined || hydrated.current) return;
    hydrated.current = true;
    if (!touched.current) setStored(loaded);
  }, [loaded]);
  const saved = useAutosave(stored, save, delay);
  return {
    ...saved,
    write: (next) => {
      touched.current = true;
      saved.write(next);
    },
  };
}
