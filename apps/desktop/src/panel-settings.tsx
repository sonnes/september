import { useEffect, useState } from "react";

import { SettingsTitle } from "@september/app-ui/blocks/setup-fields";
import { sectionFor } from "@september/core/rules/navigation";
import { Callout } from "@september/ui/components/callout";
import { Label } from "@september/ui/components/label";
import { Switch } from "@september/ui/components/switch";

import { panelFloat, panelShortcut, setPanelFloat } from "@/window";

/**
 * The panel section of Settings, on the desktop only.
 *
 * The switch shows the saved value, not the value it asked for, so a failed
 * write never leaves a switch that says one thing and does another.
 */
export function PanelSettings() {
  return (
    <div className="flex flex-col gap-8">
      <FloatSetting />
      <ShortcutSetting />
    </div>
  );
}

function FloatSetting() {
  const [float, setFloat] = useState<boolean | null>(null);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    panelFloat()
      .then(setFloat)
      .catch((reason: unknown) => {
        console.error("September could not read the panel setting.", reason);
        setError("September could not read the setting.");
      });
  }, []);

  const toggle = async () => {
    if (pending || float === null) return;
    setPending(true);
    setError("");
    try {
      await setPanelFloat(!float);
      setFloat(!float);
    } catch {
      setError("September did not save the setting. Try again.");
    } finally {
      setPending(false);
    }
  };

  return (
    <>
      <SettingsTitle
        title={sectionFor("/settings/panel").title}
        description="The panel shows Talk, Notes, and Agent beside your other apps."
      />
      <div className="flex flex-col gap-1.5">
        <div className="rounded-surface flex items-center justify-between gap-4 border px-4 py-3">
          <Label
            htmlFor="setting-panel-float"
            className="flex flex-1 cursor-pointer flex-col items-start gap-1"
          >
            <span className="text-sm font-medium">Float on top</span>
            <span
              id="setting-panel-float-description"
              className="text-muted-foreground text-xs leading-relaxed font-normal"
            >
              The panel stays above other apps, also an app in full screen, and
              shows on each desktop. Turn it off to use the panel as a normal
              window.
            </span>
          </Label>
          <Switch
            id="setting-panel-float"
            checked={float === true}
            aria-describedby="setting-panel-float-description"
            aria-disabled={pending || float === null || undefined}
            onCheckedChange={() => void toggle()}
          />
        </div>
        {error ? (
          <p role="alert" className="text-destructive text-sm">
            {error}
          </p>
        ) : null}
      </div>
    </>
  );
}

/**
 * The global key that shows and hides the panel. Another app can own the
 * key, and then the screen says so, because the key does nothing.
 */
function ShortcutSetting() {
  const [shortcut, setShortcut] = useState<{ registered: boolean; keys: string } | null>(null);

  useEffect(() => {
    panelShortcut()
      .then(setShortcut)
      .catch((reason: unknown) =>
        console.error("September could not read the global key.", reason),
      );
  }, []);

  if (!shortcut) return null;
  const keys = <kbd className="font-sans font-medium">{shortcut.keys}</kbd>;
  return (
    <div className="flex flex-col gap-3">
      <div className="flex flex-col gap-1">
        <h2 className="text-sm font-medium">Global key</h2>
        <p className="text-muted-foreground text-xs leading-relaxed">
          Show or hide the panel from anywhere with Control-Option-Space ({keys}).
        </p>
      </div>
      {shortcut.registered ? null : (
        <Callout tone="warning" title={`${shortcut.keys} is not available`}>
          Another app uses this key, so it does not show the panel. Use the
          September item in the menu bar to show the panel, or quit the other
          app and open September again.
        </Callout>
      )}
    </div>
  );
}
