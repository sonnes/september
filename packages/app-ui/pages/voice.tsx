import { useState } from "react";
import { Mic, Plus, Volume2 } from "lucide-react";
import { Button } from "@september/ui/components/button";
import { Callout } from "@september/ui/components/callout";
import {
  Sheet,
  SheetContent,
  SheetDescription,
  SheetHeader,
  SheetTitle,
  SheetTrigger,
} from "@september/ui/components/sheet";
import { ChoiceKey } from "@september/app-ui/blocks/pick-list";
import { Skeleton } from "@september/ui/components/skeleton";
import { navFor } from "@september/core/rules/navigation";
import { platform } from "@platform/adapter";
import type { Voice } from "@september/app-ui/platform";
import { useConnections, useKeepCreatedVoice, useVoices } from "@september/app-ui/services/connections";
import { heardVoices as heardSetting } from "@september/app-ui/services/settings";
import {
  heardVoices,
  providerFor,
  speakerOf,
  speechServices,
  VOICE_SAMPLE_TEXT,
  type SpeechSettings as Speech,
} from "@september/core/rules/voice";
import { play } from "@september/app-ui/services/player";
import type { CreatedVoice } from "@september/app-ui/services/cloning";
import { Screen } from "@september/app-ui/blocks/screen";
import { ElevenLabsImpactLink, KeyPanel } from "@september/app-ui/blocks/services";
import { SpeechSettings } from "@september/app-ui/blocks/speech-settings";
import { speak, speechSettings, updateSpeech, useSpeechSettings } from "@september/app-ui/services/speech";
import { useVoiceCloneDraft, VoiceCloneForm } from "@september/app-ui/blocks/voice-clone";
import { VoicePicker } from "@september/app-ui/blocks/voice-picker";

/**
 * The voice screen: who speaks, which voice, how it sounds, and making a
 * voice of your own.
 *
 * An account holds a hundred voices, each one worth hearing before it is
 * chosen, and that list wants a whole screen. The sound card is here and in
 * the rail beside a space, where a change is heard next to the sentence being
 * written.
 */
export function VoiceScreen() {
  const speech = useSpeechSettings();
  const { provider } = speech;
  const voiceId = speech.voiceId ?? "";
  const { connections, checking } = useConnections();
  const connected = checking ? null : connections.elevenlabs.connected;
  // The order is read once. A voice heard now joins Heard lately on the next
  // visit, so a row never moves under a user who is scanning the list.
  const [heardBefore] = useState(() => heardSetting.get());
  const [problem, setProblem] = useState("");
  const cloud = speakerOf(provider) === "elevenlabs";
  const listed = useVoices(cloud && connected === true);
  const voices = listed.data ?? null;

  const show = (reason: unknown) =>
    setProblem(reason instanceof Error ? reason.message : String(reason));

  // One field of the setting changes at a time. The rest comes from the
  // store, so a slider moved in the rail card is not written back over.
  const change = (patch: Partial<Speech>) => {
    setProblem("");
    updateSpeech(patch).catch(show);
  };

  const hear = (voice: Voice) => {
    if (!voice.preview_url) return;
    setProblem("");
    play(voice.preview_url).catch(show);
    heardSetting.set(heardVoices(heardSetting.get(), voice.id)).catch(show);
  };

  return (
    <Screen
      title="Voice"
      description={navFor("/voice").description}
      action={
        <Button type="button" onClick={() => void speak(VOICE_SAMPLE_TEXT)}>
          <Volume2 aria-hidden />
          Hear it
        </Button>
      }
    >
      {problem ? (
        <p role="alert" className="text-destructive text-sm">
          {problem}
        </p>
      ) : null}
      <section className="space-y-3">
        <h2 className="text-sm font-semibold">Who speaks</h2>
        <div role="radiogroup" aria-label="Who speaks" className="grid gap-2">
          {speechServices(platform.voice.systemDescription).map((service) => (
            <ChoiceKey
              key={service.value}
              value={service.value}
              checked={speakerOf(provider) === service.value}
              tabbable={speakerOf(provider) === service.value}
              onChoose={() => change({ provider: providerFor(service.value, provider) })}
            >
              <span className="min-w-0 flex-1 space-y-1">
                <span className="block text-sm font-medium">{service.label}</span>
                <span className="text-muted-foreground block text-sm">{service.description}</span>
              </span>
            </ChoiceKey>
          ))}
        </div>

        {cloud && connected === false ? (
          <Callout tone="warning" title="No ElevenLabs key is stored">
            This device speaks instead until you connect ElevenLabs below.
          </Callout>
        ) : null}

        <div className="space-y-3 rounded-surface border p-4">
          <h3 className="text-sm font-semibold">ElevenLabs account</h3>
          <KeyPanel
            provider="elevenlabs"
            onConnected={() => change({ provider: providerFor("elevenlabs", provider) })}
          />
          <ElevenLabsImpactLink />
        </div>
      </section>

      {cloud && connected ? (
        <section className="space-y-3">
          <h2 className="text-sm font-semibold">Which voice</h2>
          {listed.error ? (
            <p role="alert" className="text-destructive text-sm">
              {listed.error.message}
            </p>
          ) : voices === null ? (
            <Skeleton className="h-24 w-full" />
          ) : voices.length === 0 ? (
            <p className="text-muted-foreground text-sm">
              No voices came back from ElevenLabs.
            </p>
          ) : (
            <div role="group" aria-label="Voices">
              <VoicePicker
                voices={voices}
                heard={heardBefore}
                value={voiceId}
                onPick={(next) => change({ voiceId: next })}
                onHear={hear}
                name="Voices"
              />
            </div>
          )}
        </section>
      ) : cloud ? null : (
        <p className="text-muted-foreground text-sm">
          This device controls the available system voices.
        </p>
      )}

      <section className="space-y-1">
        <h2 className="text-sm font-semibold">Sound</h2>
        <div className="-mx-4">
          <SpeechSettings place="voice" />
        </div>
      </section>

      <CloneSheet connected={connected} />
    </Screen>
  );
}

/**
 * Cloning opens in a sheet over the Voice page. The samples live in the
 * draft of the page, so a sheet that closes by mistake keeps them.
 */
function CloneSheet({ connected }: { connected: boolean | null }) {
  const [open, setOpen] = useState(false);
  const draft = useVoiceCloneDraft();
  const keepCreatedVoice = useKeepCreatedVoice();

  const handleCreated = async (created: CreatedVoice) => {
    await updateSpeech({
      // A new clone speaks through the ElevenLabs service in use.
      provider: providerFor("elevenlabs", speechSettings().provider),
      voiceId: created.id,
    });
    keepCreatedVoice(created);
    setOpen(false);
  };

  return (
    <Sheet open={open} onOpenChange={setOpen}>
      <SheetTrigger asChild>
        <button
          type="button"
          className="focus-attention hover:bg-accent flex min-h-16 w-full items-center gap-3 rounded-surface border border-dashed border-primary/50 bg-primary/5 px-4 py-3 text-left transition-colors"
        >
          <span className="text-brand flex size-reach shrink-0 items-center justify-center rounded-control border bg-background">
            <Mic className="size-5" aria-hidden />
          </span>
          <span className="min-w-0 flex-1">
            <span className="block text-sm font-semibold">Clone your voice</span>
            <span className="text-muted-foreground block text-sm">
              Record or upload a few samples to make a personal voice.
            </span>
          </span>
          <span className="text-brand flex shrink-0 items-center gap-2 text-sm font-semibold">
            <Plus className="size-4" aria-hidden />
            Clone
          </span>
        </button>
      </SheetTrigger>
      <SheetContent className="w-full overflow-y-auto sm:max-w-2xl">
        <SheetHeader>
          <SheetTitle>Clone your voice</SheetTitle>
          <SheetDescription>
            Add clear samples with only your voice. September sends them to
            ElevenLabs when you create the voice.
          </SheetDescription>
        </SheetHeader>
        <div className="px-4">
          <VoiceCloneForm connected={connected} draft={draft} onCreated={handleCreated} />
        </div>
      </SheetContent>
    </Sheet>
  );
}
