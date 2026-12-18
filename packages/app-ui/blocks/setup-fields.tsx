import { useEffect, useId, useRef, useState, type ReactNode } from "react";

import { Button } from "@september/ui/components/button";
import { Input } from "@september/ui/components/input";
import { Label } from "@september/ui/components/label";
import { Textarea } from "@september/ui/components/textarea";

import {
  DEFAULT_ANSWERS,
  SPEAKING_STYLES,
  type SetupAnswers,
} from "@september/core/rules/onboarding";
import { useAutosave } from "@september/app-ui/services/autosave";
import { updateSetup, useSetup } from "@september/app-ui/services/settings";

/**
 * A titled part of a setup screen. With `htmlFor`, the title is the label of
 * that field.
 */
export function Section({
  title,
  description,
  htmlFor,
  children,
}: {
  title: string;
  description: string;
  htmlFor?: string;
  children: ReactNode;
}) {
  return (
    <section className="flex flex-col gap-3">
      <div>
        {htmlFor ? (
          <Label htmlFor={htmlFor} className="text-base font-semibold">
            {title}
          </Label>
        ) : (
          <h2 className="text-base font-semibold">{title}</h2>
        )}
        <p className="text-muted-foreground text-sm">{description}</p>
      </div>
      {children}
    </section>
  );
}

/**
 * Three styles and Custom. The instructions field shows only for Custom, so a
 * stray edit cannot change every suggestion. A form that keeps the answer
 * itself, such as a setup step, sets `delay` to 0 to get each keystroke.
 */
export function SpeakingStyle({
  value,
  onChange,
  delay = 500,
}: {
  value: string;
  onChange: (value: string) => void;
  delay?: number;
}) {
  const preset = SPEAKING_STYLES.find((option) => option.value === value);
  const [custom, setCustom] = useState(!preset);

  return (
    <Section title="Speaking style" description="How September writes for you, in every feature.">
      <div className="flex flex-wrap gap-2">
        {SPEAKING_STYLES.map((option) => {
          const on = !custom && preset?.label === option.label;
          return (
            <Button
              key={option.label}
              type="button"
              variant={on ? "default" : "outline"}
              aria-pressed={on}
              onClick={() => {
                setCustom(false);
                onChange(option.value);
              }}
              className="rounded-full px-4"
            >
              {option.label}
            </Button>
          );
        })}
        <Button
          type="button"
          variant={custom ? "default" : "outline"}
          aria-pressed={custom}
          onClick={() => setCustom(true)}
          className="rounded-full px-4"
        >
          Custom
        </Button>
      </div>
      {custom ? (
        <SavedText label="Your instructions" value={value} onSave={onChange} delay={delay} />
      ) : (
        <p className="text-muted-foreground text-sm">{preset?.value}</p>
      )}
    </Section>
  );
}

/**
 * The name and the personal words of the person. Every feature reads them, so
 * they show with or without a provider. A name is needed, so an empty field
 * keeps the last name and says so.
 */
export function ProfileFields({
  name,
  personalWords,
  onChange,
}: {
  name: string;
  personalWords: string;
  onChange: (patch: Partial<Pick<SetupAnswers, "name" | "personalWords">>) => void;
}) {
  const [text, setText] = useState(name);
  const nameId = useId();
  const problemId = useId();
  const empty = !text.trim();

  return (
    <Section title="Profile" description="Who you are, and the words that are yours.">
      <div className="flex flex-col gap-1.5">
        <Label htmlFor={nameId} className="text-sm font-medium">
          Name
        </Label>
        <Input
          id={nameId}
          value={text}
          autoComplete="name"
          aria-invalid={empty || undefined}
          aria-describedby={empty ? problemId : undefined}
          className="max-w-md"
          onChange={(event) => {
            setText(event.target.value);
            const next = event.target.value.trim();
            if (next) onChange({ name: next });
          }}
        />
        {empty ? (
          <p id={problemId} className="text-destructive text-sm">
            Enter a name. September keeps {name} until you do.
          </p>
        ) : null}
      </div>
      <SavedText
        label="Personal words"
        value={personalWords}
        onSave={(next) => onChange({ personalWords: next })}
        delay={500}
      />
      <p className="text-muted-foreground -mt-1 text-sm">
        Names, places, and words September should know and suggest.
      </p>
    </Section>
  );
}

/**
 * A text field that keeps itself. It waits `delay` milliseconds after the
 * last keystroke, so one sentence is one write, not thirty. Leaving the field
 * keeps the words at once.
 */
function SavedText({
  label,
  value,
  onSave,
  delay,
}: {
  label: string;
  value: string;
  onSave: (value: string) => void;
  delay: number;
}) {
  const [text, setText] = useState(value);
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const fieldId = useId();

  // The buttons above can change the style, so the field follows the answer.
  useEffect(() => setText(value), [value]);
  useEffect(() => () => clearTimeout(timer.current), []);

  return (
    <div className="flex flex-col gap-1.5">
      <Label htmlFor={fieldId} className="text-sm font-medium">
        {label}
      </Label>
      <Textarea
        id={fieldId}
        value={text}
        rows={4}
        maxLength={1000}
        className="leading-relaxed"
        onChange={(event) => {
          const next = event.target.value;
          setText(next);
          clearTimeout(timer.current);
          if (delay === 0) {
            onSave(next);
            return;
          }
          timer.current = setTimeout(() => {
            timer.current = undefined;
            onSave(next);
          }, delay);
        }}
        onBlur={() => {
          if (timer.current === undefined) return;
          clearTimeout(timer.current);
          timer.current = undefined;
          onSave(text);
        }}
      />
    </div>
  );
}

/**
 * The setup answers of a Settings screen. An edit shows at once and saves
 * behind it. A failed save shows its alert from `SaveFailed`.
 */
export function useSetupAnswers() {
  const saved = useAutosave<SetupAnswers>(useSetup() ?? DEFAULT_ANSWERS, async (next) => {
    await updateSetup(next);
  });
  return {
    setup: saved.value,
    change: (patch: Partial<SetupAnswers>) => saved.write({ ...saved.current(), ...patch }),
    failed: saved.state === "failed",
    retry: saved.retry,
  };
}

/** The alert of a failed save, with a key that saves again. */
export function SaveFailed({ retry }: { retry: () => void }) {
  return (
    <div role="alert" className="space-y-2 text-sm">
      <p className="text-destructive">September did not keep the change.</p>
      <Button type="button" variant="outline" onClick={retry}>
        Retry saving
      </Button>
    </div>
  );
}

export function SettingsTitle({ title, description }: { title: string; description: string }) {
  return (
    <div className="space-y-1">
      <h1 className="text-3xl font-bold tracking-tight">{title}</h1>
      <p className="text-muted-foreground text-sm">{description}</p>
    </div>
  );
}
