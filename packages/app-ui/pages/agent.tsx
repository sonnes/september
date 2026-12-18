import { useEffect, useLayoutEffect, useMemo, useReducer, useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useNavigate } from "@tanstack/react-router";
import { MessagesSquare } from "lucide-react";

import { platform } from "@platform/adapter";
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@september/ui/components/alert-dialog";
import { Button } from "@september/ui/components/button";
import { Callout } from "@september/ui/components/callout";
import {
  agentOwesReply,
  INTRODUCTION_WAIT_MS,
  replyOwedUntil,
} from "@september/core/rules/agent/introduction";
import { AGENT_OPENERS, agentProposalIsDelete } from "@september/core/rules/agent/transcript";
import type { AgentMessage, Space } from "@september/core/rules/records";
import { SPACE_MODE_TITLES } from "@september/core/rules/navigation";
import { documentTitle } from "@september/core/rules/titles";
import {
  NEW_SPACE_CONTEXT,
  NEW_SPACE_OPENERS,
  spaceNeedsSetup,
} from "@september/core/rules/spaces";

import { hasWritingService } from "@september/app-ui/services/ai";
import { AUTOSAVE_DELAY_MS, useLoadedAutosave } from "@september/app-ui/services/autosave";
import { askAgent, resolveAgentProposal } from "@september/app-ui/services/agent";
import {
  useAgentMessages,
  useAllMessages,
  useRefreshAgentSpace,
  useUpdateSpace,
} from "@september/app-ui/services/data";
import { RightPanel, ScreenHeader } from "@september/app-ui/blocks/screen";
import { PanelRail } from "@september/app-ui/blocks/space-panel";
import { Composer } from "@september/app-ui/blocks/composer";
import { Problem } from "@september/app-ui/blocks/states";
import { SpaceDock } from "@september/app-ui/blocks/space-dock";
import { agentEnabled, spaceParams, useRememberMode, useSpaceBySlug } from "@september/app-ui/blocks/space-routes";
import { SpaceTitle } from "@september/app-ui/blocks/space-title";
import {
  AgentLetter,
  Transcript,
  TranscriptEmpty,
} from "@september/app-ui/blocks/agent-transcript";

export function AgentScreen({ slug }: { slug: string }) {
  const { space, spaces } = useSpaceBySlug(slug, "agent");
  const navigate = useNavigate();
  // An address saved before the user turned the agent off opens Talk.
  const off = !agentEnabled();

  useEffect(() => {
    if (off && space) void navigate({ ...spaceParams(space, "talk"), replace: true });
  }, [off, space, navigate]);

  if (!space || off) return null;
  return <Agent key={space.id} space={space} spaces={spaces} />;
}

const agentDraftKey = (spaceId: string) => `agent-draft:${spaceId}`;

/**
 * The unfinished request of a space, kept as a device setting. A slow typist
 * who goes to Talk, Notes, or Settings finds the words where they left them.
 */
function useAgentDraft(spaceId: string) {
  const saved = useQuery({
    queryKey: ["agent-draft", spaceId],
    queryFn: async () => (await platform.store.getSetting<string>(agentDraftKey(spaceId))) ?? "",
  });
  return useLoadedAutosave(
    saved.isSuccess ? saved.data : undefined,
    "",
    async (words: string) => {
      await platform.store.putSetting(agentDraftKey(spaceId), words);
    },
    AUTOSAVE_DELAY_MS,
  );
}

/**
 * The words of an answer that streams in. A model sends many pieces a frame,
 * so the screen draws the newest once a frame at most.
 */
function usePartial(): [string, (text: string) => void] {
  const [partial, setPartial] = useState("");
  const next = useRef<string | null>(null);
  const frame = useRef(0);
  useEffect(() => () => cancelAnimationFrame(frame.current), []);
  const show = (text: string) => {
    // An empty answer clears at once, so a finished turn leaves no tail.
    if (!text) {
      cancelAnimationFrame(frame.current);
      frame.current = 0;
      next.current = null;
      setPartial("");
      return;
    }
    next.current = text;
    if (frame.current) return;
    frame.current = requestAnimationFrame(() => {
      frame.current = 0;
      if (next.current !== null) setPartial(next.current);
      next.current = null;
    });
  };
  return [partial, show];
}

/** How near the foot a reader must be for a new answer to keep the scroll there. */
const PINNED_PX = 48;

function Agent({ space, spaces }: { space: Space; spaces: Space[] }) {
  const navigate = useNavigate();
  const { data: messages, error } = useAgentMessages(space.id);
  const rows = messages ?? [];
  // A space that has still to be told what it is for. Its first turn is its
  // setup: the agent names it, describes it, and writes its first phrases.
  const needsSetup = spaceNeedsSetup(space, rows);
  // Whether the screen is *showing* that first turn, which outlasts needing
  // it: the description reaches the space before the model answers, so the
  // space stops needing setup while the turn setting it up is still running.
  // A console that changed its words under a user who is waiting on it would
  // read as though the press had gone somewhere else.
  const [settingUp, setSettingUp] = useState(false);
  const setup = needsSetup || settingUp;
  // The words the stripe reads while a space is being set up, and nothing to
  // read at all once it is: an ordinary turn keeps its prompt away from
  // speech-oriented suggestions.
  const { data: everyMessage } = useAllMessages(setup);
  const patch = useUpdateSpace();
  const draft = useAgentDraft(space.id);
  const [busy, setBusy] = useState(false);
  const [partial, setPartial] = usePartial();
  const [problem, setProblem] = useState("");
  const [confirming, setConfirming] = useState<AgentMessage | null>(null);
  const scroller = useRef<HTMLDivElement>(null);
  const pinned = useRef(true);
  useRememberMode(space, "agent");

  const pending = rows.some((row) => row.tool_state === "pending");
  // A turn this screen did not start still belongs to it. The introduction
  // of a new space runs on past the screen that asked for it, so an owed
  // reply is how this one knows work is in flight.
  const working = busy || agentOwesReply(rows, Date.now());
  const owedUntil = replyOwedUntil(rows);
  const [, wake] = useReducer((count: number) => count + 1, 0);
  // The screen draws again when the wait ends, so it stops saying a reply is coming.
  useEffect(() => {
    const wait = owedUntil === null ? 0 : owedUntil - Date.now();
    if (wait <= 0) return;
    const timer = setTimeout(wake, wait);
    return () => clearTimeout(timer);
  }, [owedUntil]);

  // A new row or more words keep the foot in view, but only for a reader who
  // is there. A reader who scrolled up to read stays where they are.
  useLayoutEffect(() => {
    const box = scroller.current;
    if (box && pinned.current) box.scrollTop = box.scrollHeight;
  }, [rows.length, partial]);

  // This space has none of its own words yet, so the stripe reads what the
  // user has said everywhere else: the words a user writes with one person
  // help the words they write with another.
  const history = useMemo(
    () =>
      (everyMessage ?? [])
        .filter((message) => message.type === "user")
        .map((message) => message.text),
    [everyMessage],
  );

  const refresh = useRefreshAgentSpace(space.id);

  /**
   * Sends what the user wrote, and sets the space up when it is the first
   * thing said in it.
   *
   * The words become the space's description before a model reads them, so a
   * writing service that never answers still leaves a space that says what it
   * is for. The turn that follows runs under the introduction prompt: it reads
   * the space, names it, writes its description, and writes its first phrases,
   * as ordinary tool calls in this transcript. The user asked for the space,
   * and that press is the approval.
   */
  const ask = async (text: string) => {
    if (busy || pending) return;
    setBusy(true);
    setProblem("");
    setPartial("");
    try {
      if (needsSetup) {
        setSettingUp(true);
        await patch.mutateAsync({ id: space.id, context: text });
      }
      await askAgent(space, text, {
        onPartial: setPartial,
        intro: needsSetup,
        // The setup turn is a chain of calls, not one, so it is given the
        // longer wait that an introduction is allowed.
        signal: needsSetup
          ? AbortSignal.timeout(INTRODUCTION_WAIT_MS)
          : undefined,
      });
      draft.write("");
    } catch (reason) {
      setProblem(reason instanceof Error ? reason.message : String(reason));
    } finally {
      await refresh();
      setPartial("");
      setSettingUp(false);
      setBusy(false);
    }
  };

  /**
   * Puts an opener in the field.
   *
   * It starts the first sentence, and after that it starts the next one, so a
   * user who has said who they speak to can press again to say what about.
   */
  const addOpener = (opener: string) => {
    const current = draft.current();
    draft.write(current.trim() ? `${current.trim()} ${opener}` : opener);
  };

  const resolve = async (proposal: AgentMessage, approve: boolean) => {
    if (busy) return;
    setBusy(true);
    setProblem("");
    setPartial("");
    setConfirming(null);
    try {
      await resolveAgentProposal(space, proposal, approve, {
        onPartial: setPartial,
      });
    } catch (reason) {
      setProblem(reason instanceof Error ? reason.message : String(reason));
    } finally {
      await refresh();
      setPartial("");
      setBusy(false);
    }
  };

  return (
    <>
      <title>{documentTitle(space.title, SPACE_MODE_TITLES.agent)}</title>
      <ScreenHeader heading={`${space.title} · ${SPACE_MODE_TITLES.agent}`}>
        <SpaceTitle space={space} mode="agent" />
      </ScreenHeader>

      <div className="@container flex min-h-0 flex-1 flex-col gap-3 p-2 md:p-4">
        {/* The same order as Talk: the conversation and the stripes give way
            first, and the column scrolls last, so the field and the dock are
            never under other content. */}
        <div className="mx-auto flex min-h-0 w-full max-w-[calc(48rem+0.75rem)] flex-1 flex-col gap-2.5 overflow-y-auto px-1.5 pb-1">
          {error ? <Problem error={error} /> : null}
          {problem ? (
            <Callout role="alert" tone="destructive">
              {problem}
            </Callout>
          ) : null}

          <div
            ref={scroller}
            onScroll={(event) => {
              const box = event.currentTarget;
              pinned.current = box.scrollHeight - box.scrollTop - box.clientHeight < PINNED_PX;
            }}
            className="flex min-h-32 flex-1 flex-col gap-3 overflow-y-auto py-4"
          >
            {/* A turn in flight is drawn even before its first row is
                stored: the transcript is where this screen says it is
                working, and a first turn that drew nothing would look like a
                press that went nowhere for as long as the model took. */}
            {rows.length === 0 && !working && !partial ? (
              setup ? (
                // A space nobody has said anything about yet asks the one
                // question that fills it. The openers stop mid-sentence, so a
                // press costs nothing and the words that follow are the
                // user's.
                <TranscriptEmpty
                  icon={<MessagesSquare className="size-6" aria-hidden />}
                  title="What is this space for?"
                  openers={NEW_SPACE_OPENERS}
                  onOpener={addOpener}
                  // A user who came to speak reaches Talk in one press.
                  footer={
                    <Button
                      type="button"
                      variant="outline"
                      onClick={() => navigate(spaceParams(space, "talk"))}
                    >
                      Go to Talk
                    </Button>
                  }
                >
                  Your words tell September what this space is for. Talk reads
                  them for every suggestion and every phrase.
                </TranscriptEmpty>
              ) : (
                <TranscriptEmpty
                  icon={<AgentLetter size={28} />}
                  title="What shall we change?"
                  openers={AGENT_OPENERS}
                  onOpener={addOpener}
                >
                  The agent reads this space on its own, and changes it when
                  you ask. Only deleting waits for your approval.
                </TranscriptEmpty>
              )
            ) : (
              <Transcript
                rows={rows}
                busy={working}
                partial={partial}
                space={space}
                onApprove={(row) =>
                  agentProposalIsDelete(row)
                    ? setConfirming(row)
                    : void resolve(row, true)
                }
                onReject={(row) => void resolve(row, false)}
              />
            )}
          </div>

          {!hasWritingService() ? (
            <Callout tone="info" className="shrink-0">
              <p>Connect AI Assistance before asking the agent.</p>
              <Button
                type="button"
                variant="outline"
                onClick={() => navigate({ to: "/settings/writing" })}
              >
                Open AI Assistance settings
              </Button>
            </Callout>
          ) : null}

          {/* Setting a space up is writing a description, and the stripe is
              what makes that cheap: this space has no words of its own yet, so
              it reads the words the user has written everywhere else. An
              ordinary turn keeps its prompt away from speech suggestions. */}
          <Composer
            mode={setup ? "setup" : "agent"}
            spaceId={space.id}
            context={setup ? NEW_SPACE_CONTEXT : (space.context ?? "")}
            draft={draft.value}
            onDraft={draft.write}
            onAction={(text) => void ask(text)}
            pending={working || pending || !hasWritingService()}
            history={setup ? history : undefined}
            suggestions={setup}
            note={
              pending
                ? "Approve or reject the proposed change before asking again."
                : undefined
            }
          />
        </div>

        <SpaceDock
          current={space}
          spaces={spaces}
          mode="agent"
        />
      </div>

      <RightPanel>
        <PanelRail spaceId={space.id} />
      </RightPanel>

      <DeleteProposalDialog
        proposal={confirming}
        onClose={() => setConfirming(null)}
        onConfirm={() => confirming && void resolve(confirming, true)}
      />
    </>
  );
}

function DeleteProposalDialog({
  proposal,
  onClose,
  onConfirm,
}: {
  proposal: AgentMessage | null;
  onClose: () => void;
  onConfirm: () => void;
}) {
  return (
    <AlertDialog
      open={proposal !== null}
      onOpenChange={(open) => !open && onClose()}
    >
      <AlertDialogContent>
        <AlertDialogHeader>
          <AlertDialogTitle>Delete this item?</AlertDialogTitle>
          <AlertDialogDescription>
            The agent will delete it from this space. You cannot undo this.
          </AlertDialogDescription>
        </AlertDialogHeader>
        <AlertDialogFooter>
          <AlertDialogCancel onClick={onClose}>Keep it</AlertDialogCancel>
          <AlertDialogAction variant="destructive" onClick={onConfirm}>
            Delete
          </AlertDialogAction>
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  );
}
