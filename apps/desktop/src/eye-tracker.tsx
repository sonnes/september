import { useCallback, useEffect, useRef, useState } from "react";
import { Camera, CircleStop, Crosshair, Play, X } from "lucide-react";

import { useEscape } from "@september/app-ui/blocks/keymap";
import { Screen } from "@september/app-ui/blocks/screen";
import { Badge } from "@september/ui/components/badge";
import { Button } from "@september/ui/components/button";
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@september/ui/components/card";

import {
  advanceBoxCalibration,
  calibrationPoints,
  mapCalibratedPoint,
  type GazePoint,
  startBoxCalibration,
  type BoxCalibration,
  type BoxCalibrationSession,
} from "@/rules/eye-tracker";
import {
  startGaze,
  stopGaze,
  type GazeEvent,
  type GazeFrame,
  type GazeState,
} from "@/services/gaze";

type RunState = "off" | "starting" | "running" | "error";

const STATE_MESSAGES: Record<GazeState, string> = {
  starting: "Starting camera…",
  ready: "Both eyes found.",
  noFace: "Keep one face in view.",
  lowConfidence: "Move into clearer light and keep both eyes open.",
  permissionDenied: "Allow September to use the camera in System Settings.",
  unavailable: "Eye tracking is not available on this Mac.",
  error: "The camera stopped.",
  stopped: "Camera is off.",
};

const FAILED: readonly GazeState[] = ["permissionDenied", "unavailable", "error"];

/**
 * How long a lost face must stay lost before calibration says so. A blink or
 * a turn of the head lasts less, and the dot to look at stays on the screen.
 */
const STATUS_SETTLE_MS = 600;

const lookAt = (index: number) =>
  `Look at dot ${index + 1} of ${calibrationPoints.length} and hold your gaze steady.`;

/** The bytes of a base64 string. `Uint8Array.fromBase64` is fast where it exists. */
function decodeBase64(text: string): Uint8Array {
  const fromBase64 = (Uint8Array as { fromBase64?: (text: string) => Uint8Array }).fromBase64;
  if (fromBase64) return fromBase64(text);
  const binary = atob(text);
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
  return bytes;
}

/** Stops the camera when no control waits on the answer. A failed stop goes to the console. */
const stopInBackground = () =>
  stopGaze().catch((reason: unknown) =>
    console.error("September could not stop the camera.", reason),
  );

/**
 * Draws one preview. The canvas keeps its size and the picture buffer while
 * the size of the preview stays the same, so a frame allocates no new store.
 */
function drawFeed(
  canvas: HTMLCanvasElement,
  frame: GazeFrame,
  image: { current: ImageData | null },
) {
  const context = canvas.getContext("2d");
  if (!context) return;

  const rgba = decodeBase64(frame.pixelsBase64);
  if (rgba.length !== frame.width * frame.height * 4) return;

  if (canvas.width !== frame.width) canvas.width = frame.width;
  if (canvas.height !== frame.height) canvas.height = frame.height;
  if (image.current?.width !== frame.width || image.current.height !== frame.height) {
    image.current = new ImageData(frame.width, frame.height);
  }
  image.current.data.set(rgba);
  context.putImageData(image.current, 0, 0);
}

function CameraBox({
  calibration,
  calibrationIndex,
  frame,
  point,
}: {
  calibration: BoxCalibration | null;
  calibrationIndex: number | null;
  frame: GazeFrame | null;
  point: GazePoint | null;
}) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const image = useRef<ImageData | null>(null);
  const pointer = point && calibration
    ? mapCalibratedPoint(point, calibration)
    : null;
  const target = calibrationIndex === null
    ? null
    : calibrationPoints[calibrationIndex];

  useEffect(() => {
    if (canvasRef.current && frame) drawFeed(canvasRef.current, frame, image);
  }, [frame]);

  return (
    <div className="relative flex aspect-video items-center justify-center overflow-hidden rounded-surface border bg-zinc-950 shadow-sm">
      {frame ? (
        <canvas
          ref={canvasRef}
          aria-label="Live camera feed"
          className="size-full object-contain"
          role="img"
        />
      ) : (
        <div className="flex flex-col items-center gap-3 px-6 text-center text-zinc-300">
          <Camera aria-hidden="true" className="size-8" />
          <p className="text-sm">Start the camera to test eye tracking.</p>
        </div>
      )}

      {pointer ? (
        <span
          aria-hidden="true"
          className="pointer-events-none absolute size-5 -translate-x-1/2 -translate-y-1/2 rounded-full border-2 border-white bg-indigo-600 shadow-lg"
          data-testid="eye-pointer"
          style={{ left: `${pointer.x * 100}%`, top: `${pointer.y * 100}%` }}
        />
      ) : null}

      {target ? (
        <span
          aria-hidden="true"
          className="pointer-events-none absolute flex size-11 -translate-x-1/2 -translate-y-1/2 items-center justify-center rounded-full border-2 border-white bg-indigo-600/80 shadow-lg"
          data-testid="calibration-target"
          style={{ left: `${target.x * 100}%`, top: `${target.y * 100}%` }}
        >
          <span className="size-3 rounded-full bg-white" />
        </span>
      ) : null}
    </div>
  );
}

export function EyeTracker() {
  const [runState, setRunState] = useState<RunState>("off");
  const [status, setStatus] = useState(STATE_MESSAGES.stopped);
  const [frame, setFrame] = useState<GazeFrame | null>(null);
  const [point, setPoint] = useState<GazePoint | null>(null);
  const [calibration, setCalibration] = useState<BoxCalibration | null>(null);
  const [calibrationIndex, setCalibrationIndex] = useState<number | null>(null);
  const calibrationSession = useRef<BoxCalibrationSession | null>(null);
  const pendingStatus = useRef<ReturnType<typeof setTimeout> | null>(null);

  const clearPendingStatus = useCallback(() => {
    if (pendingStatus.current !== null) clearTimeout(pendingStatus.current);
    pendingStatus.current = null;
  }, []);

  const clearCalibration = useCallback(() => {
    clearPendingStatus();
    calibrationSession.current = null;
    setCalibration(null);
    setCalibrationIndex(null);
  }, [clearPendingStatus]);

  const stop = useCallback(async () => {
    setRunState("off");
    setStatus(STATE_MESSAGES.stopped);
    setFrame(null);
    setPoint(null);
    clearCalibration();
    await stopGaze().catch((error: Error) => {
      setRunState("error");
      setStatus(error.message);
    });
  }, [clearCalibration]);

  /** One gaze point, with or without a picture, moves the calibration on. */
  const onPoint = useCallback((next: GazePoint | null) => {
    setPoint(next);
    const session = calibrationSession.current;
    if (!session) return;

    const update = advanceBoxCalibration(session, next, performance.now());
    if (update.outcome === "complete" && update.calibration) {
      clearPendingStatus();
      calibrationSession.current = null;
      setCalibration(update.calibration);
      setCalibrationIndex(null);
      setStatus("Calibration complete. Move your eyes around the box.");
    } else {
      calibrationSession.current = update.session;
      setCalibrationIndex(update.session.index);
      if (update.outcome === "retry") {
        setStatus("Keep your face visible and hold your gaze on the dot.");
      } else if (update.outcome === "invalid") {
        setStatus("Your eye points were too similar. Calibration restarted.");
      } else if (update.outcome === "advanced") {
        setStatus(lookAt(update.session.index));
      }
    }
  }, [clearPendingStatus]);

  const onEvent = useCallback((event: GazeEvent) => {
    if (event.event === "frame") {
      setFrame(event.data);
      onPoint(event.data.point);
      return;
    }
    if (event.event === "point") {
      onPoint(event.data.point);
      return;
    }

    const { state, detail } = event.data;
    const session = calibrationSession.current;
    if (FAILED.includes(state)) {
      clearPendingStatus();
      setStatus(detail ?? STATE_MESSAGES[state]);
      setRunState("error");
      void stopInBackground();
    } else if (!session) {
      setStatus(detail ?? STATE_MESSAGES[state]);
    } else if (state === "ready") {
      // The face is back before the lost face was said, so the dot stays.
      clearPendingStatus();
      setStatus(lookAt(session.index));
    } else if (pendingStatus.current === null) {
      pendingStatus.current = setTimeout(() => {
        pendingStatus.current = null;
        if (calibrationSession.current) setStatus(detail ?? STATE_MESSAGES[state]);
      }, STATUS_SETTLE_MS);
    }
  }, [clearPendingStatus, onPoint]);

  const start = useCallback(async () => {
    setRunState("starting");
    setStatus(STATE_MESSAGES.starting);
    setFrame(null);
    setPoint(null);
    clearCalibration();
    try {
      await startGaze(onEvent);
      setRunState("running");
    } catch (error) {
      setRunState("error");
      setStatus(error instanceof Error ? error.message : String(error));
      void stopInBackground();
    }
  }, [clearCalibration, onEvent]);

  const calibrating = calibrationIndex !== null;

  const beginCalibration = useCallback(() => {
    if (runState !== "running" || !point || calibrating) return;
    calibrationSession.current = startBoxCalibration(performance.now());
    setCalibration(null);
    setCalibrationIndex(0);
    setStatus(lookAt(0));
  }, [calibrating, point, runState]);

  const cancelCalibration = useCallback(() => {
    clearCalibration();
    setStatus("Calibration cancelled.");
  }, [clearCalibration]);

  useEscape(calibrating ? cancelCalibration : null);

  useEffect(() => clearPendingStatus, [clearPendingStatus]);
  useEffect(() => () => void stopInBackground(), []);

  const running = runState === "starting" || runState === "running";
  const canCalibrate = calibrating || (runState === "running" && !!point);
  const calibrationMessage = calibrating
    ? `Calibrating corner ${calibrationIndex + 1} of ${calibrationPoints.length}.`
    : calibration
      ? "The pointer is calibrated to this box."
      : running
        ? "Calibrate before testing the pointer."
        : "Start the camera, then calibrate.";

  return (
    <Screen
      title="Eye tracker"
      description="A camera-box test bed. The virtual pointer cannot leave this box or press anything."
      action={(
        <Button
          aria-pressed={running}
          onClick={() => void (running ? stop() : start())}
          size="lg"
          type="button"
          variant={running ? "outline" : "default"}
        >
          {running ? <CircleStop aria-hidden="true" /> : <Play aria-hidden="true" />}
          {running ? "Stop camera" : "Start camera"}
        </Button>
      )}
    >
      <Card className="mx-auto w-full max-w-4xl">
        <CardHeader>
          <div className="flex items-start justify-between gap-4">
            <div className="space-y-2">
              <CardTitle>Camera feed</CardTitle>
              <CardDescription>The feed follows your face. Calibrate, then move your eyes.</CardDescription>
            </div>
            <Badge variant={runState === "error" ? "destructive" : running ? "default" : "secondary"}>
              {runState === "off" ? "Off" : runState === "starting" ? "Starting" : runState === "running" ? "Running" : "Error"}
            </Badge>
          </div>
        </CardHeader>
        <CardContent className="space-y-4">
          <CameraBox
            calibration={calibration}
            calibrationIndex={calibrationIndex}
            frame={frame}
            point={point}
          />
          <div className="flex flex-col gap-3 sm:flex-row sm:items-center">
            <Button
              aria-disabled={!canCalibrate}
              onClick={calibrating ? cancelCalibration : beginCalibration}
              size="lg"
              type="button"
              variant="outline"
            >
              {calibrating ? <X aria-hidden="true" /> : <Crosshair aria-hidden="true" />}
              {calibrating ? "Cancel calibration" : calibration ? "Recalibrate" : "Calibrate"}
            </Button>
            <p className="text-foreground text-sm font-medium">{calibrationMessage}</p>
          </div>
          <p className="text-muted-foreground text-sm" role="status">
            {status}
          </p>
          <p className="text-muted-foreground text-sm">
            The feed stays in memory and stops when you leave this page.
          </p>
        </CardContent>
      </Card>
    </Screen>
  );
}
