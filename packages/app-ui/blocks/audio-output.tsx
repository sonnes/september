import { useId } from "react";
import { Headphones, Mic } from "lucide-react";

import { cn } from "@september/ui";
import { Button } from "@september/ui/components/button";
import {
  DropdownMenu,
  DropdownMenuCheckboxItem,
  DropdownMenuContent,
  DropdownMenuLabel,
  DropdownMenuRadioGroup,
  DropdownMenuRadioItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@september/ui/components/dropdown-menu";

import { usePanel } from "@september/app-ui/blocks/chrome";
import { PanelSheet } from "@september/app-ui/blocks/panel-header";
import { PickList } from "@september/app-ui/blocks/pick-list";
import { useSoundOutputs, useVirtualMicrophone } from "@september/app-ui/services/sound";

/**
 * Which speaker September plays through, and whether calls hear September.
 *
 * Both voices follow September's sound output. The microphone belongs beside
 * Speak because it carries what Speak makes. The panel opens a sheet of keys,
 * because a menu closes when a dwell moves away from it. The web app opens a
 * menu.
 */
export function AudioOutput() {
  const panel = usePanel();
  const { outputs, chosen, choose: move } = useSoundOutputs();
  const { supported, status: microphone, change: changeMicrophone } = useVirtualMicrophone();
  const hintId = useId();

  const devices = outputs.data ?? [];
  const selected = devices.find((device) => device.uid === chosen.data);
  const microphoneOn = microphone.data?.active ?? false;
  const microphoneAvailable = Boolean(supported && microphone.data);
  const microphoneBlocked = !microphoneAvailable || changeMicrophone.isPending;
  // The browser has no microphone status, and still names the Mac feature.
  const microphoneName = microphone.data?.name ?? "September Microphone";
  // While calls hear September, the key says what to check when they do not.
  const hint = microphoneOn ? microphone.data?.detail : null;
  const detail = microphoneAvailable
    ? (microphone.data?.detail ?? "Send spoken messages to calling apps")
    : "Unavailable on this device";

  const onOpen = (open: boolean) => {
    panel?.setOutputOpen(open);
    if (!open) return;
    // A device plugged in while the app runs appears when the menu opens.
    void outputs.refetch();
    void chosen.refetch();
    if (supported) void microphone.refetch();
  };

  const toggleMicrophone = (checked: boolean) => {
    if (!microphoneBlocked) changeMicrophone.mutate(checked);
  };

  const problem =
    move.error || changeMicrophone.error ? (
      <p className="text-destructive-text px-2 py-1.5 text-sm" role="alert">
        {String(move.error ?? changeMicrophone.error)}
      </p>
    ) : null;

  // One key, so the tools row keeps its room. The name of the output is in
  // the menu, and in the name that a screen reader says. A green dot shows
  // that calls hear September.
  const trigger = (
    <Button
      type="button"
      size="icon"
      variant="outline"
      aria-label={`Sound output: ${selected?.name ?? "not chosen"}. ${microphoneName} ${microphoneOn ? "on" : "off"}`}
      aria-describedby={hint ? hintId : undefined}
      aria-haspopup={panel ? "dialog" : "menu"}
      title={hint ? `${selected?.name ?? "Sound output"}. ${hint}` : (selected?.name ?? "Sound output")}
      onClick={panel ? () => onOpen(true) : undefined}
      className="relative size-11"
    >
      <Headphones aria-hidden />
      {microphoneOn ? (
        <span
          aria-hidden
          className="ring-background absolute top-2 right-2 size-2.5 rounded-full bg-emerald-500 ring-2"
        />
      ) : null}
      {hint ? (
        <span id={hintId} className="sr-only">
          {hint}
        </span>
      ) : null}
    </Button>
  );

  if (panel) {
    return (
      <>
        {trigger}
        <PanelSheet
          open={panel.outputOpen}
          onClose={() => onOpen(false)}
          title="Sound output"
        >
          <PickList
            rows={devices.map((device) => ({ id: device.uid, name: device.name }))}
            value={chosen.data ?? ""}
            onPick={(uid) => move.mutate(uid)}
            label="Find a sound output"
            name="September audio"
            columns={1}
          />
          <p className="text-muted-foreground text-sm font-medium">
            Use voice in calls
          </p>
          <button
            type="button"
            role="switch"
            aria-checked={microphoneOn}
            aria-disabled={microphoneBlocked || undefined}
            onClick={() => toggleMicrophone(!microphoneOn)}
            className={cn(
              "focus-attention key-disabled bg-background hover:bg-accent flex min-h-reach items-center gap-3 rounded-control border px-4 py-2 text-left transition-colors",
              microphoneOn && "border-brand bg-primary/5",
            )}
          >
            <Mic className="size-5 shrink-0" aria-hidden />
            <span className="flex min-w-0 flex-1 flex-col">
              <span className="text-base font-medium">{microphoneName}</span>
              <span className="text-muted-foreground text-sm">{detail}</span>
            </span>
            <span aria-hidden className="text-sm font-semibold">
              {microphoneOn ? "On" : "Off"}
            </span>
          </button>
          {problem}
        </PanelSheet>
      </>
    );
  }

  return (
    <DropdownMenu onOpenChange={onOpen}>
      <DropdownMenuTrigger asChild>{trigger}</DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="w-72">
        <DropdownMenuLabel className="text-muted-foreground text-xs">
          September audio
        </DropdownMenuLabel>
        <DropdownMenuRadioGroup
          value={chosen.data ?? ""}
          onValueChange={(uid) => move.mutate(uid)}
        >
          {devices.map((device) => (
            <DropdownMenuRadioItem key={device.uid} value={device.uid}>
              {device.name}
            </DropdownMenuRadioItem>
          ))}
        </DropdownMenuRadioGroup>
        <DropdownMenuSeparator />
        <DropdownMenuLabel className="text-muted-foreground text-xs">
          Use voice in calls
        </DropdownMenuLabel>
        {/* The item keeps the focus while it does nothing, so a switch user
            keeps their place. */}
        <DropdownMenuCheckboxItem
          checked={microphoneOn}
          aria-disabled={microphoneBlocked || undefined}
          className="key-disabled"
          onSelect={(event) => event.preventDefault()}
          onCheckedChange={(checked) => toggleMicrophone(checked === true)}
        >
          <Mic aria-hidden />
          <span className="flex flex-col">
            <span>{microphoneName}</span>
            <span className="text-muted-foreground text-xs font-normal">
              {detail}
            </span>
          </span>
        </DropdownMenuCheckboxItem>
        {problem}
      </DropdownMenuContent>
    </DropdownMenu>
  );
}
