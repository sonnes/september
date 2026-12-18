import { useEffect, useId, useState } from "react";
import { useNavigate } from "@tanstack/react-router";

import { cn } from "@september/ui";
import { Label } from "@september/ui/components/label";

import { useSpaces, useUpdateSpace } from "@september/app-ui/services/data";
import { spaceParams } from "@september/app-ui/blocks/space-routes";
import type { Space, SpaceMode } from "@september/core/rules/records";
import { freeTitle } from "@september/core/rules/spaces";

/**
 * The name of the space. A new name changes the address of the space too.
 *
 * In a screen header it reads as the title. `labelled` draws it as a field
 * with a visible label and a border, for a sheet that holds only the name.
 */
export function SpaceTitle({
  space,
  mode = "talk",
  labelled = false,
}: {
  space: Space;
  mode?: SpaceMode;
  labelled?: boolean;
}) {
  const fieldId = useId();
  const navigate = useNavigate();
  const update = useUpdateSpace();
  const { data: spaces } = useSpaces();
  const [title, setTitle] = useState(space.title ?? "");
  // Why the last name was refused, or nothing. It clears as the user types.
  const [taken, setTaken] = useState("");

  useEffect(() => {
    setTitle(space.title ?? "");
    setTaken("");
  }, [space.id, space.title]);

  const save = () => {
    const next = title.trim();
    if (!next || next === space.title) {
      setTitle(space.title ?? "");
      setTaken("");
      return;
    }

    // One slug names one space. A name that another space holds would send
    // this address to that space, so nothing is written and the words of the
    // user stay in the field for them to change.
    const others = (spaces ?? [])
      .filter((one) => one.id !== space.id)
      .map((one) => one.title);

    if (!freeTitle(next, others)) {
      setTaken(`Another space is already called ${next}.`);
      return;
    }

    setTaken("");
    update.mutate(
      { id: space.id, title: next },
      {
        onSuccess: () =>
          navigate({ ...spaceParams({ title: next }, mode), replace: true }),
        onError: () => setTaken("September did not save the name. Try again."),
      },
    );
  };

  return (
    <span
      className={cn(
        "flex min-w-0 flex-1 flex-col justify-center",
        labelled && "gap-1.5",
      )}
    >
      {labelled ? <Label htmlFor={fieldId}>Space name</Label> : null}
      <input
        id={fieldId}
        value={title}
        aria-label="Space name"
        aria-invalid={Boolean(taken)}
        onChange={(event) => {
          setTitle(event.target.value);
          setTaken("");
        }}
        onBlur={save}
        onKeyDown={(event) => {
          if (event.key === "Enter") event.currentTarget.blur();
        }}
        // The field is at least the reach target high, and its words are
        // 16px, so a phone does not zoom into it.
        className={cn(
          "focus-attention min-h-reach min-w-0 rounded-control px-2 text-base font-medium transition-colors",
          labelled
            ? "border-input bg-background border px-3 shadow-xs"
            : "hover:bg-accent bg-transparent",
        )}
      />
      {taken ? (
        <span role="alert" className="text-destructive-text px-2 text-xs">
          {taken}
        </span>
      ) : null}
    </span>
  );
}
