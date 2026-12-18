import type { ReactNode } from "react";
import { act } from "react";
import { createRoot, type Root } from "react-dom/client";
import { afterEach, beforeEach, expect, it, vi } from "vitest";

import type { GazeEvent } from "./services/gaze";

const gaze = vi.hoisted(() => ({
  startGaze: vi.fn<(onEvent: (event: GazeEvent) => void) => Promise<void>>(),
  stopGaze: vi.fn<() => Promise<void>>(),
}));
vi.mock("@/services/gaze", () => gaze);
vi.mock("@september/app-ui/blocks/screen", () => ({
  Screen: ({ action, children }: { action: ReactNode; children: ReactNode }) => (
    <div>
      {action}
      {children}
    </div>
  ),
}));

const { EyeTracker } = await import("./eye-tracker");

let container: HTMLDivElement;
let root: Root;
let send: (event: GazeEvent) => void;

beforeEach(() => {
  gaze.startGaze.mockImplementation(async (onEvent) => {
    send = onEvent;
  });
  gaze.stopGaze.mockResolvedValue();
  container = document.createElement("div");
  document.body.append(container);
  root = createRoot(container);
});

afterEach(() => {
  act(() => root.unmount());
  container.remove();
  vi.clearAllMocks();
});

const status = () => container.querySelector('[role="status"]')?.textContent;
const button = (name: string) =>
  [...container.querySelectorAll("button")].find((each) => each.textContent?.includes(name))!;
const tracker = (state: GazeEvent & { event: "status" }) => act(async () => send(state));

it("says each state that the camera sends and keeps the camera on", async () => {
  await act(async () => root.render(<EyeTracker />));
  await act(async () => button("Start camera").click());
  const starting = status();

  await tracker({ event: "status", data: { state: "noFace", detail: null } });
  const noFace = status();
  expect(noFace).toBeTruthy();
  expect(noFace).not.toBe(starting);

  await tracker({ event: "status", data: { state: "lowConfidence", detail: null } });
  expect(status()).toBeTruthy();
  expect(status()).not.toBe(noFace);

  expect(gaze.stopGaze).not.toHaveBeenCalled();
  expect(button("Stop camera")).toBeDefined();
});

it("shows the reason that the camera gives", async () => {
  await act(async () => root.render(<EyeTracker />));
  await act(async () => button("Start camera").click());

  await tracker({ event: "status", data: { state: "error", detail: "No camera." } });

  expect(status()).toBe("No camera.");
  expect(gaze.stopGaze).toHaveBeenCalled();
});

const point = { x: 0.5, y: 0.5 };
const calibrate = () => button("Calibrate");
const startWithAFace = async () => {
  await act(async () => root.render(<EyeTracker />));
  await act(async () => button("Start camera").click());
  await act(async () =>
    send({ event: "frame", data: { width: 1, height: 1, pixelsBase64: "AAAAAA==", point } }),
  );
};

it("counts a gaze point that comes without a picture", async () => {
  await act(async () => root.render(<EyeTracker />));
  await act(async () => button("Start camera").click());
  await act(async () =>
    send({ event: "frame", data: { width: 1, height: 1, pixelsBase64: "AAAAAA==", point: null } }),
  );
  expect(calibrate().getAttribute("aria-disabled")).toBe("true");

  await act(async () => send({ event: "point", data: { point } }));

  expect(calibrate().getAttribute("aria-disabled")).toBe("false");
});

it("cancels a calibration with its own button", async () => {
  await startWithAFace();
  await act(async () => calibrate().click());
  expect(status()).toContain("1 of 4");

  const cancel = button("Cancel calibration");
  expect(cancel.getAttribute("aria-disabled")).toBe("false");
  await act(async () => cancel.click());

  expect(container.querySelector('[data-testid="calibration-target"]')).toBeNull();
  expect(button("Cancel calibration")).toBeUndefined();
  expect(calibrate().getAttribute("aria-disabled")).toBe("false");
});

it("cancels a calibration with Escape", async () => {
  await startWithAFace();
  await act(async () => calibrate().click());

  await act(async () =>
    document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true })),
  );

  expect(container.querySelector('[data-testid="calibration-target"]')).toBeNull();
  expect(gaze.stopGaze).not.toHaveBeenCalled();
});

it("keeps the dot to look at when a face is lost for a moment during calibration", async () => {
  await startWithAFace();
  await act(async () => calibrate().click());
  const instruction = status();

  await tracker({ event: "status", data: { state: "noFace", detail: null } });
  await tracker({ event: "status", data: { state: "ready", detail: null } });

  expect(status()).toBe(instruction);
});
