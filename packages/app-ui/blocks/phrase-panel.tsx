import { useId, useMemo, useState } from "react";

import {
  Check,
  Hash,
  Lightbulb,
  Pin,
  Plus,
  Sparkles,
  X,
  type LucideIcon,
} from "lucide-react";

import { Button } from "@september/ui/components/button";
import { Input } from "@september/ui/components/input";
import { Label } from "@september/ui/components/label";
import { cn } from "@september/ui";

import {
  useDeletePhrase,
  useMessages,
  usePhrases,
  usePutPhrase,
} from "@september/app-ui/services/data";
import { dismissedIdeas, useSetting } from "@september/app-ui/services/settings";
import { useEscape } from "@september/app-ui/blocks/keymap";
import { TaggedText } from "@september/app-ui/blocks/tagged-text";
import { CODE_MAX_LENGTH, codesInUse, validateCode } from "@september/core/rules/phrases/codes";
import { mineShortcuts, normalizeMinedText } from "@september/core/rules/phrases/mining";
import { PHRASE_TEXT_LIMIT, type SavedPhrase } from "@september/core/rules/records";

/**
 * The phrases of one space, and the shortcut ideas that come from repeated
 * messages. The layout is the layout of the web app: one line for one phrase,
 * the kept rows first, and a form above them both.
 *
 * Every key takes the reach target of the access profile, never under 48px.
 */
export function Phrases({
  spaceId,
  onInsert,
}: {
  spaceId: string;
  onInsert: (text: string) => void;
}) {
  const { data: phrases } = usePhrases(spaceId);
  const { data: allPhrases } = usePhrases();
  const { data: messages } = useMessages(spaceId);
  const putPhrase = usePutPhrase();
  const deletePhrase = useDeletePhrase();

  const dismissed = useSetting(dismissedIdeas);
  const [draft, setDraft] = useState("");
  const [draftCode, setDraftCode] = useState("");
  const phraseId = useId();
  const codeId = useId();

  const rows = phrases ?? [];

  const everyCode = useMemo(() => codesInUse(allPhrases ?? []), [allPhrases]);

  const checked = draftCode.trim()
    ? validateCode(draftCode, { existingCodes: everyCode })
    : undefined;
  const problem =
    checked && !checked.ok ? REASONS[checked.reason](checked.suggestion) : null;

  const ideas = useMemo(
    () =>
      mineShortcuts(messages ?? [], {
        existingPhrases: allPhrases ?? [],
        dismissed: new Set(dismissed),
      }),
    [messages, allPhrases, dismissed],
  );

  const keep = (text: string, code?: string) => {
    const at = Date.now();
    putPhrase.mutate({
      id: crypto.randomUUID(),
      space_id: spaceId,
      text,
      kind: "phrase",
      code,
      pinned: true,
      created_at: at,
      updated_at: at,
    });
  };

  const add = (event: React.FormEvent) => {
    event.preventDefault();
    const text = draft.trim();
    if (!text || problem) return;

    keep(text, checked?.ok ? checked.code : undefined);
    setDraft("");
    setDraftCode("");
  };

  const dismiss = (text: string) => dismissedIdeas.keep([...dismissed, normalizeMinedText(text)]);

  const kept = rows.filter((row) => row.pinned);
  const written = rows.filter((row) => !row.pinned);

  return (
    <div className="space-y-4 p-4">
      <p className="text-muted-foreground text-xs">
        Press a phrase to put it in the composer. A phrase you keep stays. A
        phrase September wrote is replaced as the conversation grows. A code
        brings its phrase up while you type.
      </p>

      <form onSubmit={add} className="space-y-2">
        <div className="flex items-end gap-2">
          <div className="flex min-w-0 flex-1 flex-col gap-1.5">
            <Label htmlFor={phraseId}>Phrase</Label>
            <Input
              id={phraseId}
              value={draft}
              maxLength={PHRASE_TEXT_LIMIT}
              className="min-w-0"
              onChange={(event) => setDraft(event.target.value)}
            />
          </div>
          {/* Wide enough for its placeholder in the code face. */}
          <div className="flex w-28 shrink-0 flex-col gap-1.5">
            <Label htmlFor={codeId}>Code</Label>
            <Input
              id={codeId}
              value={draftCode}
              placeholder="Optional"
              maxLength={CODE_MAX_LENGTH}
              aria-invalid={Boolean(problem) || undefined}
              aria-describedby={problem ? `${codeId}-problem` : undefined}
              className="font-mono"
              onChange={(event) => setDraftCode(event.target.value)}
            />
          </div>
          <Button
            type="submit"
            size="icon"
            variant="secondary"
            aria-label="Add phrase"
            className="shrink-0"
            aria-disabled={!draft.trim() || Boolean(problem) || undefined}
          >
            <Plus aria-hidden />
          </Button>
        </div>
        {problem ? (
          <p id={`${codeId}-problem`} className="text-destructive-text text-xs">
            {problem}
          </p>
        ) : null}
      </form>

      {putPhrase.isError || deletePhrase.isError ? (
        <p role="alert" className="text-destructive-text text-xs">
          September did not keep the change to the phrase. Try again.
        </p>
      ) : null}

      {rows.length === 0 ? (
        <p className="text-muted-foreground text-sm">
          Phrases show here after your first message.
        </p>
      ) : (
        <div className="space-y-4">
          {kept.length > 0 ? (
            <PhraseGroup
              label="Kept"
              icon={Pin}
              rows={kept}
              allPhrases={allPhrases ?? []}
              onInsert={onInsert}
              onChange={(next) => putPhrase.mutate(next)}
              onRemove={(id) => deletePhrase.mutate(id)}
            />
          ) : null}
          {written.length > 0 ? (
            <PhraseGroup
              label="Suggested"
              icon={Sparkles}
              rows={written}
              allPhrases={allPhrases ?? []}
              onInsert={onInsert}
              onChange={(next) => putPhrase.mutate(next)}
              onRemove={(id) => deletePhrase.mutate(id)}
            />
          ) : null}
        </div>
      )}

      {ideas.length > 0 ? (
        <section className="space-y-2">
          <GroupLabel icon={Lightbulb} label="Code ideas" />
          <ul className="space-y-1.5">
            {ideas.map((idea) => (
              <li
                key={idea.text}
                className="border-primary/20 bg-primary/5 rounded-control flex items-center gap-1 border"
              >
                <div className="min-w-0 flex-1 px-3 py-2">
                  <p className="truncate text-sm" title={idea.text}>
                    {idea.text}
                  </p>
                  <p className="text-muted-foreground text-xs">
                    Typed {idea.count} times. Code <CodeBadge code={idea.code} />
                  </p>
                </div>
                <RowButton
                  label={`Keep ${idea.text}`}
                  className="text-brand"
                  onClick={() => keep(idea.text, idea.code)}
                >
                  <Check className="size-4" aria-hidden />
                </RowButton>
                <RowButton
                  label={`Do not offer ${idea.text} again`}
                  className="hover:text-destructive-text"
                  onClick={() => dismiss(idea.text)}
                >
                  <X className="size-4" aria-hidden />
                </RowButton>
              </li>
            ))}
          </ul>
        </section>
      ) : null}
    </div>
  );
}

/** The small label above a group of rows. */
function GroupLabel({ icon: Icon, label }: { icon: LucideIcon; label: string }) {
  return (
    <div className="text-muted-foreground flex items-center gap-1.5 text-xs font-medium">
      <Icon className="size-3.5" aria-hidden />
      {label}
    </div>
  );
}

function PhraseGroup({
  label,
  icon,
  rows,
  allPhrases,
  onInsert,
  onChange,
  onRemove,
}: {
  label: string;
  icon: LucideIcon;
  rows: SavedPhrase[];
  allPhrases: SavedPhrase[];
  onInsert: (text: string) => void;
  onChange: (next: SavedPhrase) => void;
  onRemove: (id: string) => void;
}) {
  return (
    <section className="space-y-2">
      <GroupLabel icon={icon} label={label} />
      <ul className="space-y-1.5">
        {rows.map((row) => (
          <PhraseRow
            key={row.id}
            row={row}
            allPhrases={allPhrases}
            onInsert={onInsert}
            onChange={onChange}
            onRemove={() => onRemove(row.id)}
          />
        ))}
      </ul>
    </section>
  );
}

/** The code of a phrase, as a badge. A model wrote the muted ones. */
function CodeBadge({ code, muted }: { code: string; muted?: boolean }) {
  return (
    <span
      className={cn(
        "inline-flex items-center rounded-md border px-1.5 py-0.5 font-mono text-xs font-semibold",
        muted
          ? "border-border bg-muted text-muted-foreground"
          : "border-primary/30 bg-primary/10 text-brand dark:border-indigo-800 dark:bg-indigo-950 dark:text-indigo-200",
      )}
    >
      {code}
    </span>
  );
}

/** One control of a row. Every one holds the reach target of the profile. */
function RowButton({
  label,
  className,
  onClick,
  children,
}: {
  label: string;
  className?: string;
  onClick: () => void;
  children: React.ReactNode;
}) {
  return (
    <button
      type="button"
      aria-label={label}
      onClick={onClick}
      className={cn(
        "focus-attention text-muted-foreground hover:text-foreground rounded-control flex size-reach shrink-0 items-center justify-center transition-colors",
        className,
      )}
    >
      {children}
    </button>
  );
}

function PhraseRow({
  row,
  allPhrases,
  onInsert,
  onChange,
  onRemove,
}: {
  row: SavedPhrase;
  allPhrases: SavedPhrase[];
  onInsert: (text: string) => void;
  onChange: (next: SavedPhrase) => void;
  onRemove: () => void;
}) {
  const [editing, setEditing] = useState(false);

  return (
    <li className="bg-card rounded-control flex flex-wrap items-center gap-1 border">
      <button
        type="button"
        title={row.text}
        onClick={() => onInsert(row.text)}
        className="focus-attention rounded-control flex min-h-reach min-w-0 flex-1 items-center truncate px-3 py-2 text-left text-sm"
      >
        <span className="truncate">
          <TaggedText text={row.text} />
        </span>
      </button>

      {row.kind === "starter" ? (
        <span className="border-primary/50 text-brand shrink-0 rounded-md border border-dashed px-1.5 py-0.5 text-xs">
          opening
        </span>
      ) : null}

      {editing ? (
        <CodeField
          row={row}
          allPhrases={allPhrases}
          onChange={onChange}
          onDone={() => setEditing(false)}
        />
      ) : row.code ? (
        <button
          type="button"
          aria-label={`Change the code ${row.code}`}
          title={
            row.pinned
              ? "Change the code"
              : "September can replace this code. Keep the phrase to hold it."
          }
          onClick={() => setEditing(true)}
          className="focus-attention grid min-h-reach min-w-reach shrink-0 place-items-center rounded-control"
        >
          <CodeBadge code={row.code} muted={!row.pinned} />
        </button>
      ) : row.pinned ? (
        <RowButton
          label={`Add a code for ${row.text}`}
          onClick={() => setEditing(true)}
        >
          <Hash className="size-4" aria-hidden />
        </RowButton>
      ) : null}

      <RowButton
        label={row.pinned ? "Let September replace this" : "Keep this"}
        className={row.pinned ? "text-brand" : undefined}
        onClick={() => onChange({ ...row, pinned: !row.pinned })}
      >
        <Pin className={cn("size-4", row.pinned && "fill-current")} aria-hidden />
      </RowButton>

      <RowButton
        label={`Remove ${row.text}`}
        className="hover:text-destructive-text"
        onClick={onRemove}
      >
        <X className="size-4" aria-hidden />
      </RowButton>
    </li>
  );
}

/**
 * The small field that a code badge opens. Enter keeps it, Escape leaves it,
 * and a press somewhere else keeps it too.
 */
function CodeField({
  row,
  allPhrases,
  onChange,
  onDone,
}: {
  row: SavedPhrase;
  allPhrases: SavedPhrase[];
  onChange: (next: SavedPhrase) => void;
  onDone: () => void;
}) {
  const [value, setValue] = useState(row.code ?? "");
  const problemId = useId();
  useEscape(onDone);

  const checked = value.trim()
    ? validateCode(value, { existingCodes: codesInUse(allPhrases, row.id) })
    : undefined;
  const problem =
    checked && !checked.ok ? REASONS[checked.reason](checked.suggestion) : null;

  const save = () => {
    if (problem) return;
    if (!checked) {
      onChange({ ...row, code: undefined });
      onDone();
      return;
    }

    // A code the user sets is a code the user relies on, so the row is kept.
    onChange({
      ...row,
      code: checked.ok ? checked.code : row.code,
      pinned: true,
    });
    onDone();
  };

  return (
    <>
    <Input
      autoFocus
      value={value}
      aria-label={`Code for ${row.text}`}
      aria-invalid={Boolean(problem)}
      aria-describedby={problem ? problemId : undefined}
      maxLength={CODE_MAX_LENGTH}
      className={cn(
        "w-20 shrink-0 px-2 font-mono text-base",
        problem && "border-destructive",
      )}
      onChange={(event) => setValue(event.target.value)}
      onBlur={save}
      onKeyDown={(event) => {
        if (event.key === "Enter") {
          event.preventDefault();
          save();
        }
      }}
    />
    {/* The reason takes the last line of the row, under the keys. */}
    {problem ? (
      <p
        id={problemId}
        role="alert"
        className="text-destructive-text order-last basis-full px-3 pb-2 text-xs"
      >
        {problem}
      </p>
    ) : null}
    </>
  );
}

const REASONS: Record<
  "format" | "dictionary" | "duplicate",
  (suggestion?: string) => string
> = {
  format: () => "A code is 2 to 5 letters or numbers.",
  dictionary: (suggestion) =>
    `That is a word you might type. ${suggestion ? `Try ${suggestion}.` : ""}`,
  duplicate: (suggestion) =>
    `Another phrase has that code. ${suggestion ? `Try ${suggestion}.` : ""}`,
};
