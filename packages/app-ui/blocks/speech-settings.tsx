import { useId, useState } from "react";

import { Link } from "@tanstack/react-router";
import { Minus, Plus, Volume2 } from "lucide-react";

import { Button } from "@september/ui/components/button";
import { Label } from "@september/ui/components/label";
import { Slider } from "@september/ui/components/slider";
import { Switch } from "@september/ui/components/switch";

import { PickList } from "@september/app-ui/blocks/pick-list";
import { SaveFailed } from "@september/app-ui/blocks/setup-fields";
import { useConnections } from "@september/app-ui/services/connections";
import { useAutosave } from "@september/app-ui/services/autosave";
import {
  speak,
  updateSpeech,
  useSpeechSettings,
} from "@september/app-ui/services/speech";
import {
  cloudSound,
  DEFAULT_SPEECH,
  DIALOGUE_MODELS,
  dialogueModelFrom,
  EXPRESSIONS,
  expressionOf,
  expressionSound,
  hasAudioTags,
  hasSimilarity,
  stabilityFor,
  V3_STABILITY,
  SPEED_RANGE,
  VOICE_MODELS,
  VOICE_SAMPLE_TEXT,
  withAudioTags,
  type SpeechSettings as Speech,
} from "@september/core/rules/voice";

/** The step of a slider and of its keys. */
const STEP = 0.05;

/**
 * The sound of the voice, in the card of the right rail.
 *
 * The sound is heard in the next sentence, so it belongs beside the
 * conversation: a voice that reads too fast is heard while talking, and a user
 * who must leave the space to mend it loses the words they were writing.
 * Every change is kept as it is made, so there is no Save button to forget.
 *
 * Speed comes first, because almost every voice has it. An ElevenLabs voice
 * then shows its model, and three presets and Custom. A preset sets the
 * stability and the similarity, and keeps the model. Custom shows each of
 * them. The expressive audio tags switch ElevenLabs to the Dialogue voice,
 * which has two Eleven v3 models and no speed, so it shows its models and the
 * three presets, which are the three stability modes of Eleven v3.
 * The service and the list of voices live on `/voice`, which has the room, so
 * the card in the rail links there. `/voice` shows the card too, with
 * `place="voice"`.
 */
export function SpeechSettings({ place = "rail" }: { place?: "rail" | "voice" }) {
  const stored = useSpeechSettings();
  // A slider shows each step at once. The store follows behind it.
  const saved = useAutosave(stored, async (next) => {
    await updateSpeech(next);
  });
  const settings = saved.value;
  const { connections } = useConnections();
  const connected = connections.elevenlabs.connected;
  const [custom, setCustom] = useState(() => expressionOf(stored) === "custom");

  const change = (next: Partial<Speech>) => saved.write({ ...saved.current(), ...next });

  const dialogue = hasAudioTags(settings);
  const cloud = settings.provider === "elevenlabs" && connected;
  const tagsId = useId();
  const expressive = cloud || (dialogue && connected);
  const soundModel = cloudSound(settings, "live").modelId;
  const preset =
    custom && !dialogue
      ? "custom"
      : expressionOf({ ...settings, modelId: soundModel });

  return (
    <div className="space-y-5 p-4">
      {saved.state === "failed" ? <SaveFailed retry={saved.retry} /> : null}
      <p className="text-muted-foreground text-xs">
        How your voice sounds in every space. A change is kept as you make it.
      </p>

      {place === "rail" ? (
        <Button asChild variant="outline" className="w-full">
          <Link to="/voice">Change voice…</Link>
        </Button>
      ) : null}

      {(cloud || dialogue) && connected ? (
        <div className="flex min-h-reach items-center justify-between gap-4 rounded-surface border px-4 py-3">
          <Label htmlFor={tagsId} className="flex flex-1 cursor-pointer flex-col items-start gap-1">
            <span className="text-sm font-medium">Expressive audio tags (laughs, sighs)</span>
            <span
              id={`${tagsId}-description`}
              className="text-muted-foreground text-xs leading-relaxed font-normal"
            >
              Eleven v3 reads tags such as [laughs] and [sighs]. Speed stays at 1.0x while this is on.
            </span>
          </Label>
          <Switch
            id={tagsId}
            checked={dialogue}
            aria-describedby={`${tagsId}-description`}
            onCheckedChange={(on) => change(withAudioTags(on))}
          />
        </div>
      ) : null}

      {dialogue ? null : (
        <Range
          id="speed"
          label="Speed"
          low="Slower"
          high="Faster"
          min={SPEED_RANGE.min}
          max={SPEED_RANGE.max}
          value={settings.speed}
          onChange={(speed) => change({ speed })}
        />
      )}

      {cloud ? (
        <Group title="Voice model">
          <PickList
            rows={VOICE_MODELS.map((model) => ({ ...model }))}
            columns={1}
            value={settings.modelId}
            onPick={(modelId) =>
              change({
                modelId,
                ...(preset === "custom"
                  ? { stability: stabilityFor(modelId, settings.stability) }
                  : expressionSound(preset, modelId)),
              })
            }
            label="Search models"
            name="Voice model"
          />
        </Group>
      ) : null}

      {dialogue && expressive ? (
        <Group title="Voice model">
          <PickList
            rows={DIALOGUE_MODELS.map((model) => ({ ...model }))}
            columns={1}
            value={dialogueModelFrom(settings.dialogueModelId)}
            onPick={(dialogueModelId) => change({ dialogueModelId })}
            label="Search models"
            name="Voice model"
          />
        </Group>
      ) : null}

      {expressive ? (
        <Group title="Expression">
          <div className="flex flex-wrap gap-2">
            {EXPRESSIONS.map(({ key, label }) => (
              <Chip
                key={key}
                on={preset === key}
                onClick={() => {
                  setCustom(false);
                  change(expressionSound(key, soundModel));
                }}
              >
                {label}
              </Chip>
            ))}
            {dialogue ? null : (
              <Chip on={preset === "custom"} onClick={() => setCustom(true)}>
                Custom
              </Chip>
            )}
          </div>

          {preset === "custom" ? (
            <CustomSound settings={settings} change={change} />
          ) : null}
        </Group>
      ) : null}

      {/* The change is heard here, so the user never sends a message to find
          out what it did. */}
      <Button
        type="button"
        className="w-full"
        onClick={() => void speak(VOICE_SAMPLE_TEXT)}
      >
        <Volume2 aria-hidden />
        Hear it
      </Button>
      <Button
        type="button"
        variant="outline"
        className="w-full"
        onClick={() => {
          setCustom(false);
          change({
            modelId: DEFAULT_SPEECH.modelId,
            ...expressionSound("natural", dialogue ? soundModel : undefined),
            speed: DEFAULT_SPEECH.speed,
          });
        }}
      >
        Reset to default sound
      </Button>
    </div>
  );
}

/**
 * The stability and the similarity. Eleven v3 has no similarity setting and takes
 * three stability modes, so it shows three choices in place of two sliders.
 */
function CustomSound({
  settings,
  change,
}: {
  settings: Speech;
  change: (next: Partial<Speech>) => void;
}) {
  const v3 = !hasSimilarity(settings.modelId);

  return (
    <div className="space-y-4 pt-1">
      {v3 ? (
        <div className="space-y-2">
          <span className="text-sm font-medium">Steadiness</span>
          <div className="flex flex-wrap gap-2">
            {V3_STABILITY.map(({ label, value }) => (
              <Chip
                key={label}
                on={settings.stability === value}
                onClick={() => change({ stability: value })}
              >
                {label}
              </Chip>
            ))}
          </div>
        </div>
      ) : (
        <>
          <Range
            id="stability"
            label="Steadiness"
            low="Expressive"
            high="Consistent"
            min={0}
            max={1}
            value={settings.stability}
            onChange={(stability) => change({ stability })}
          />
          <Range
            id="similarity"
            label="Likeness"
            low="Natural"
            high="Exact"
            min={0}
            max={1}
            value={settings.similarity}
            onChange={(similarity) => change({ similarity })}
          />
        </>
      )}
    </div>
  );
}

/**
 * One slider with its words at both ends, and a key on each side that moves
 * it one step. A switch or a dwell reaches a key where a drag is hard, and
 * the value beside the label says each change aloud.
 */
function Range({
  id,
  label,
  low,
  high,
  min,
  max,
  value,
  onChange,
}: {
  id: string;
  label: string;
  low: string;
  high: string;
  min: number;
  max: number;
  value: number;
  onChange: (value: number) => void;
}) {
  const current = Number(value);
  const atMin = current <= min;
  const atMax = current >= max;
  // Steps of 0.05 add up to 1.1500000000000001 in floating point, so the
  // value snaps to two places.
  const step = (by: number) =>
    onChange(Math.min(max, Math.max(min, Number((current + by).toFixed(2)))));
  const fieldId = `panel-${id}`;

  return (
    <div className="space-y-2">
      <div className="flex items-baseline justify-between">
        <Label htmlFor={fieldId}>{label}</Label>
        <output
          htmlFor={fieldId}
          aria-live="polite"
          className="text-muted-foreground text-xs tabular-nums"
        >
          {current.toFixed(2)}
        </output>
      </div>
      <div className="flex items-center gap-3">
        <Button
          type="button"
          variant="outline"
          size="icon"
          className="size-reach shrink-0"
          aria-label={`Decrease ${label}`}
          aria-disabled={atMin}
          onClick={() => {
            if (!atMin) step(-STEP);
          }}
        >
          <Minus aria-hidden />
        </Button>
        <Slider
          id={fieldId}
          min={min}
          max={max}
          step={STEP}
          value={[current]}
          aria-label={label}
          onValueChange={([next]) => onChange(next)}
        />
        <Button
          type="button"
          variant="outline"
          size="icon"
          className="size-reach shrink-0"
          aria-label={`Increase ${label}`}
          aria-disabled={atMax}
          onClick={() => {
            if (!atMax) step(STEP);
          }}
        >
          <Plus aria-hidden />
        </Button>
      </div>
      <div className="text-muted-foreground flex justify-between text-xs">
        <span>{low}</span>
        <span>{high}</span>
      </div>
    </div>
  );
}

/** A choice that stays pressed while it is in use. */
function Chip({
  on,
  onClick,
  children,
}: {
  on: boolean;
  onClick: () => void;
  children: React.ReactNode;
}) {
  return (
    <Button
      type="button"
      variant={on ? "default" : "outline"}
      aria-pressed={on}
      onClick={onClick}
      className="rounded-full px-4"
    >
      {children}
    </Button>
  );
}

/** One titled part of the card. */
function Group({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <section className="space-y-3">
      <h3 className="text-sm font-semibold">{title}</h3>
      {children}
    </section>
  );
}
