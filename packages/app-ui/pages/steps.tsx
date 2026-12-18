import { useEffect, useId, useRef, useState, type FormEvent, type ReactNode } from "react";

import { useQueryClient } from "@tanstack/react-query";
import { useNavigate } from "@tanstack/react-router";
import { Button } from "@september/ui/components/button";
import { Input } from "@september/ui/components/input";
import { RadioGroup } from "@september/ui/components/radio-group";

import { useDraft } from "@september/app-ui/blocks/onboarding-draft";
import { AccessForm } from "@september/app-ui/blocks/access-form";
import { Section, SpeakingStyle } from "@september/app-ui/blocks/setup-fields";
import { VoicePicker } from "@september/app-ui/blocks/voice-picker";
import {
  CloudStatus,
  ElevenLabsImpactLink,
  KeyPanel,
  offeredWritingServices,
  ServiceChoice,
  Status,
  writingServiceOf,
} from "@september/app-ui/blocks/services";
import { withProvider } from "@september/core/rules/model-config";
import { openingPath } from "@september/core/rules/navigation";
import {
  defaultServices,
  FIRST_SPACE_TITLE,
  nextStep,
  previousStep,
  stepFor,
  type StepPath,
} from "@september/core/rules/onboarding";
import { speechServices, voiceList } from "@september/core/rules/voice";
import { documentTitle } from "@september/core/rules/titles";
import { platform } from "@platform/adapter";
import { useConnections, useVoices } from "@september/app-ui/services/connections";
import { spacesQuery, useCreateSpace } from "@september/app-ui/services/data";
import { play } from "@september/app-ui/services/player";
import { saveSetup } from "@september/app-ui/services/settings";
import { updateSpeech } from "@september/app-ui/services/speech";

// Below `sm` the action takes the whole row, which is the widest target available.
const ACTION = "w-full px-6 font-semibold sm:w-auto";

function Step({
  path,
  children,
  footer,
}: {
  path: StepPath;
  children: ReactNode;
  footer: ReactNode;
}) {
  const navigate = useNavigate();
  const step = stepFor(path);
  const back = previousStep(path);

  return (
    <div className="flex min-h-0 w-full flex-1 flex-col gap-6">
      {/* The step indicator's short label, not the heading, which is a
          sentence and does not fit a tab. */}
      <title>{documentTitle(step.label, "Setup")}</title>
      <div className="flex shrink-0 items-start justify-between gap-4">
        <div className="flex flex-col gap-2">
          <h1 className="text-2xl leading-tight font-bold md:text-3xl lg:text-4xl">
            {step.title}
          </h1>
          <p className="max-w-2xl text-sm leading-relaxed text-muted-foreground md:text-base">
            {step.subtitle}
          </p>
        </div>
        {back && (
          <Button
            type="button"
            variant="outline"
            size="lg"
            title="Go back"
            onClick={() => navigate({ to: back })}
            aria-label="Go back"
            className="min-h-reach min-w-reach shrink-0 px-3 sm:px-4"
          >
            <span aria-hidden="true">←</span>
            <span className="hidden sm:inline">Back</span>
          </Button>
        )}
      </div>

      {/* The padding inside the scroll edge keeps a focus ring whole, and the
          margin gives the space back. */}
      <div className="-m-[7px] min-h-0 flex-1 overflow-y-auto p-[7px]">{children}</div>

      <div className="flex shrink-0 flex-col gap-4 border-t border-zinc-200 pt-4 sm:flex-row sm:items-center sm:justify-between sm:pt-6">
        <p className="text-xs text-muted-foreground">{step.helper}</p>
        <div className="flex flex-col-reverse gap-2 sm:flex-row sm:items-center">
          {footer}
        </div>
      </div>
    </div>
  );
}

export function WelcomeStep() {
  const navigate = useNavigate();

  return (
    <Step
      path="/welcome"
      footer={
        <Button
          type="button"
          size="lg"
          className={ACTION}
          onClick={() => navigate({ to: nextStep("/welcome")! })}
        >
          {stepFor("/welcome").action}
        </Button>
      }
    >
      <div className="max-w-2xl space-y-4 text-sm leading-relaxed md:text-base">
        <h3 className="text-xl font-semibold">Terms &amp; privacy</h3>
        <ul className="list-disc space-y-3 pl-5">
          <li><strong>Your words stay yours.</strong> Data stays on your device unless you use cloud features. Keep backups.</li>
          <li><strong>You choose cloud services.</strong> They receive relevant text or recordings and may charge you. Website hosting and analytics process visit information.</li>
          <li><strong>Free and open source.</strong> A personal project in India, under the MIT License, with no warranty or guaranteed support. Your legal rights remain.</li>
          <li><strong>Keep another way to communicate urgent needs.</strong> September can fail.</li>
        </ul>
        <p>Continuing does not give consent to optional data processing.</p>
        <div className="flex flex-col gap-3 sm:flex-row">
          <Button type="button" variant="outline"
            onClick={() => void platform.device.openInBrowser("https://september.to/terms-of-service")}>
            Terms of Service
          </Button>
          <Button type="button" variant="outline"
            onClick={() => void platform.device.openInBrowser("https://september.to/privacy-policy")}>
            Privacy Policy
          </Button>
        </div>
      </div>
    </Step>
  );
}

/**
 * How the person chooses things. It comes first after Welcome, so a person
 * who uses a switch or their eyes meets a screen that fits them from here on.
 * The answers apply when the person continues, so an arrow key that passes
 * Switch does not start the scan.
 */
export function ChooseStep() {
  const navigate = useNavigate();
  const { draft, setDraft } = useDraft();
  const [access, setAccess] = useState(draft.access);

  return (
    <Step
      path="/choose"
      footer={
        <Button
          type="button"
          size="lg"
          className={ACTION}
          onClick={() => {
            const next = { ...draft, access };
            setDraft(() => next);
            navigate({ to: nextStep("/choose")! });
          }}
        >
          {stepFor("/choose").action}
        </Button>
      }
    >
      <AccessForm value={access} onChange={setAccess} />
    </Step>
  );
}

export function ProfileStep() {
  const navigate = useNavigate();
  const { draft, setDraft } = useDraft();
  const [name, setName] = useState(draft.name);
  const [speakingStyle, setSpeakingStyle] = useState(draft.speakingStyle);
  const nameId = useId();
  const named = Boolean(name.trim());

  function submit(event: FormEvent) {
    event.preventDefault();
    if (!named) return;
    setDraft((current) => ({
      ...current,
      name: name.trim(),
      speakingStyle,
    }));
    navigate({ to: nextStep("/profile")! });
  }

  return (
    <form onSubmit={submit} className="flex min-h-0 flex-1 flex-col">
      <Step
        path="/profile"
        footer={
          <Button
            type="submit"
            size="lg"
            className={ACTION}
            aria-disabled={!named}
          >
            {stepFor("/profile").action}
          </Button>
        }
      >
        <div className="space-y-8">
          <Section
            title="Name"
            description="Used in September's profile on this device."
            htmlFor={nameId}
          >
            <Input
              id={nameId}
              value={name}
              onChange={(event) => setName(event.target.value)}
              placeholder="Your name"
              autoComplete="name"
              required
              className="max-w-md"
            />
          </Section>

          <SpeakingStyle value={speakingStyle} onChange={setSpeakingStyle} delay={0} />
        </div>
      </Step>
    </form>
  );
}

export function ConnectStep() {
  const navigate = useNavigate();
  const { draft, setDraft } = useDraft();
  const { connections, checking } = useConnections();
  const appleAvailable = connections.apple.available;
  const openrouterConnected = connections.openrouter.connected;
  const elevenlabsConnected = connections.elevenlabs.connected;
  const voices = useVoices(elevenlabsConnected);
  const listed = elevenlabsConnected ? (voices.data ?? []) : [];
  const [picked, setPicked] = useState("");
  const voiceId = listed.some((voice) => voice.id === picked)
    ? picked
    : (voiceList(listed, [], "")[0]?.id ?? "");
  const [problem, setProblem] = useState("");
  const [starting, setStarting] = useState(false);
  const voiceOptions = speechServices(platform.voice.systemDescription);
  const client = useQueryClient();
  const createSpace = useCreateSpace();

  // The step answers itself once, so a supported Mac needs no action. A
  // service that connects later does not undo a choice the person made.
  const defaulted = useRef(false);
  useEffect(() => {
    if (checking || defaulted.current) return;
    defaulted.current = true;
    setDraft((current) =>
      defaultServices(current, { appleAvailable, openrouterConnected, elevenlabsConnected }),
    );
  }, [checking, appleAvailable, openrouterConnected, elevenlabsConnected, setDraft]);

  /**
   * Keeps the setup and opens Talk. A person with no space gets a first one
   * with the starter phrases, so the first screen after setup is one they
   * can speak from.
   */
  async function start() {
    // `/voice` owns the voice, in the `speech` setting. Setup seeds it, so the
    // voice chosen here is the voice that speaks the first message.
    await updateSpeech({
      provider: draft.voiceService,
      voiceId: draft.voiceService === "elevenlabs" ? voiceId || null : null,
    });
    await saveSetup(draft);
    const spaces = await client.fetchQuery(spacesQuery());
    const opened = spaces.length
      ? spaces
      : [await createSpace.mutateAsync(FIRST_SPACE_TITLE)];
    await navigate({ to: openingPath(null, opened, platform.capabilities) });
  }

  function submit() {
    if (starting) return;
    setProblem("");
    setStarting(true);
    start().catch((reason: unknown) => {
      setProblem(reason instanceof Error ? reason.message : String(reason));
      setStarting(false);
    });
  }

  function hear(url: string) {
    setProblem("");
    play(url).catch((reason: unknown) =>
      setProblem(reason instanceof Error ? reason.message : String(reason)),
    );
  }

  return (
    <Step
      path="/connect"
      footer={
        <Button
          type="button"
          size="lg"
          className={ACTION}
          aria-disabled={starting}
          onClick={submit}
        >
          {stepFor("/connect").action}
        </Button>
      }
    >
      <div className="space-y-8">
        {problem ? (
          <p role="alert" className="text-destructive text-sm">
            {problem}
          </p>
        ) : null}
        <Section
          title="AI Assistance"
          description="September suggests words and finishes sentences while you type."
        >
          <RadioGroup
            aria-label="AI Assistance"
            className="gap-3"
            value={draft.defaultModel.service}
            onValueChange={(value) => {
              const service = writingServiceOf(value);
              if (!service || (service === "apple" && !appleAvailable)) return;
              setDraft((current) => ({ ...current, ...withProvider(current, service) }));
            }}
          >
            {offeredWritingServices(connections).map((option) => (
              <ServiceChoice
                key={option.value}
                value={option.value}
                label={option.label}
                description={option.description}
                selected={draft.defaultModel.service === option.value}
                unready={option.value === "apple" && !appleAvailable}
                badge={
                  option.value === "apple" ? (
                    <Status
                      tone={appleAvailable ? "ready" : "warn"}
                      text={appleAvailable ? "Ready" : "Turn it on in System Settings"}
                    />
                  ) : option.value === "openrouter" ? (
                    <CloudStatus checking={checking} status={connections.openrouter} />
                  ) : null
                }
              >
                {option.value === "apple" && !appleAvailable && connections.apple.reason ? (
                  <p className="text-foreground text-xs leading-relaxed">
                    {connections.apple.reason}
                  </p>
                ) : null}
                {option.value === "openrouter" ? (
                  <KeyPanel provider="openrouter" />
                ) : null}
              </ServiceChoice>
            ))}
          </RadioGroup>
        </Section>

        <Section title="Voice" description="The voice that speaks your messages out loud.">
          <RadioGroup
            aria-label="Voice"
            className="gap-3"
            value={draft.voiceService}
            onValueChange={(value) => {
              const voiceService = voiceOptions.find((option) => option.value === value)?.value;
              if (voiceService) setDraft((current) => ({ ...current, voiceService }));
            }}
          >
            {voiceOptions.map((option) => (
              <ServiceChoice
                key={option.value}
                value={option.value}
                label={option.label}
                description={option.description}
                selected={draft.voiceService === option.value}
                badge={
                  option.value === "system" ? (
                    <Status tone="ready" text="Ready" />
                  ) : (
                    <CloudStatus checking={checking} status={connections.elevenlabs} />
                  )
                }
              >
                {option.value === "elevenlabs" ? (
                  <>
                    <KeyPanel provider="elevenlabs" />
                    <ElevenLabsImpactLink />
                    {voices.error ? (
                      <p role="alert" className="text-destructive text-sm">
                        {voices.error.message}
                      </p>
                    ) : null}
                    {listed.length > 0 ? (
                      <VoicePicker
                        voices={listed}
                        value={voiceId}
                        onPick={setPicked}
                        onHear={(voice) => hear(voice.preview_url!)}
                        name="Voice"
                        compact
                      />
                    ) : null}
                  </>
                ) : null}
              </ServiceChoice>
            ))}
          </RadioGroup>
        </Section>
      </div>
    </Step>
  );
}
