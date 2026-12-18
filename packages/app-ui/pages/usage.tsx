import { useMemo, useState } from "react";
import { Download, Keyboard } from "lucide-react";

import { Button } from "@september/ui/components/button";
import {
  formatCost,
  formatCount,
  QuietStat,
  TimeRangeSelect,
  UsageCard,
} from "@september/app-ui/blocks/usage";
import { SettingsTitle } from "@september/app-ui/blocks/setup-fields";
import { sectionFor } from "@september/core/rules/navigation";
import { DAY_MS } from "@september/core/rules/time";
import {
  sourceLabel,
  type SpendBucket,
  type TimeRange,
  USAGE_RETENTION_MS,
} from "@september/core/rules/usage-summary";
import { serviceName } from "@september/core/rules/services";
import { downloadUsageCsv, useElevenLabsQuota, useUsage } from "@september/app-ui/services/usage";

const SHORT_LIST = 8;

/** Red text that keeps its contrast on the dark card. */
const PROBLEM_TEXT = "text-red-700 dark:text-red-300";

export function UsageSettings() {
  const [range, setRange] = useState<TimeRange>("month");
  const [showAll, setShowAll] = useState(false);
  const { summary, calls, isPending, error } = useUsage(range);
  const { data: quota } = useElevenLabsQuota();
  const visibleCalls = useMemo(
    () => (showAll ? calls : calls.slice(0, SHORT_LIST)),
    [calls, showAll],
  );
  const label = range === "day" ? "today" : `this ${range}`;

  return (
    <div className="flex flex-col gap-8">
      <SettingsTitle
        title={sectionFor("/settings/usage").title}
        description={`What September used in the last ${USAGE_RETENTION_MS / DAY_MS} days. This report stays on this device.`}
      />

      <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
        <TimeRangeSelect value={range} onChange={setRange} />
        <Button
          type="button"
          variant="outline"
          aria-disabled={calls.length === 0}
          onClick={() => {
            if (calls.length > 0) downloadUsageCsv(calls);
          }}
        >
          <Download aria-hidden />
          Download CSV
        </Button>
      </div>

      {isPending ? (
        <div className="bg-muted h-64 animate-pulse rounded-surface" />
      ) : error ? (
        <p className={`${PROBLEM_TEXT} rounded-surface border border-dashed p-8 text-center text-sm`}>
          {error.message}
        </p>
      ) : (
        <>
          <UsageCard className="bg-primary/5 md:grid md:grid-cols-[minmax(0,1fr)_minmax(240px,0.62fr)] md:items-end md:gap-10">
            <div className="space-y-5">
              <h2 className="text-brand flex items-center gap-2 text-sm font-bold">
                <Keyboard className="size-4" aria-hidden />
                Efficiency
              </h2>
              <div className="text-7xl leading-none font-bold">
                {Math.round(summary.messages.efficiency)}%
              </div>
              <p className="text-muted-foreground max-w-xl text-lg leading-relaxed">
                less typing {label}. You typed{" "}
                <strong className="text-foreground font-semibold">
                  {formatCount(summary.messages.total_keys_typed)} keys
                </strong>{" "}
                to say{" "}
                <strong className="text-foreground font-semibold">
                  {formatCount(summary.messages.total_text_length)} characters
                </strong>
                .
              </p>
            </div>
            <div className="mt-8 grid gap-3 sm:grid-cols-2 md:mt-0 md:grid-cols-1">
              <QuietStat
                label="Keystrokes saved"
                value={formatCount(summary.messages.keystrokes_saved)}
              />
              <QuietStat
                label="Messages spoken"
                value={formatCount(summary.messages.total_messages)}
              />
            </div>
          </UsageCard>

          <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
            <QuietStat label="Reported spend" value={formatCost(summary.services.total_usd)} />
            <QuietStat
              label="Voice credits"
              value={formatCount(quota?.character_count ?? summary.services.total_credits)}
            />
            <QuietStat label="Tokens" value={formatCount(summary.services.total_tokens)} />
            <QuietStat label="Requests" value={formatCount(summary.services.total_calls)} />
          </div>

          {quota ? (
            <p className="text-muted-foreground text-xs">
              ElevenLabs: {formatCount(quota.character_count)} of{" "}
              {formatCount(quota.character_limit)} credits used
              {quota.resets_at
                ? ` · resets ${new Date(quota.resets_at * 1_000).toLocaleDateString(undefined, {
                    day: "numeric",
                    month: "short",
                  })}`
                : ""}
            </p>
          ) : null}

          <Breakdown title="Services" rows={summary.services.by_provider} />
          <Breakdown title="Features" rows={summary.services.by_feature} />

          <UsageCard>
            <div className="mb-5">
              <h2 className="text-base font-semibold">Recent requests</h2>
              <p className="text-muted-foreground text-sm">
                Newest first. Spoken messages are counted on their own, not here.
              </p>
            </div>
            {visibleCalls.length === 0 ? (
              <p className="text-muted-foreground rounded-control border border-dashed p-6 text-sm">
                No requests in this period.
              </p>
            ) : (
              <div className="overflow-x-auto">
                <table className="w-full min-w-[680px] text-left text-sm">
                  <thead className="text-muted-foreground border-b text-xs">
                    <tr>
                      <th className="pb-3 font-medium">When</th>
                      <th className="pb-3 font-medium">Feature</th>
                      <th className="pb-3 font-medium">Service</th>
                      <th className="pb-3 text-right font-medium">Units</th>
                      <th className="pb-3 text-right font-medium">Time</th>
                      <th className="pb-3 text-right font-medium">Result</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y">
                    {visibleCalls.map((call) => (
                      <tr key={call.id}>
                        <td className="py-3 pr-4 whitespace-nowrap">
                          {new Date(call.timestamp).toLocaleString(undefined, {
                            month: "short",
                            day: "numeric",
                            hour: "numeric",
                            minute: "2-digit",
                          })}
                        </td>
                        <td className="py-3 pr-4 capitalize">{call.feature}</td>
                        <td className="py-3 pr-4">
                          <div className="font-medium">{serviceName(call.provider)}</div>
                          <div className="text-muted-foreground max-w-52 truncate text-xs">{call.model}</div>
                        </td>
                        <td className="py-3 text-right whitespace-nowrap">
                          {call.characters !== undefined
                            ? `${formatCount(call.characters)} characters`
                            : `${formatCount((call.input_tokens ?? 0) + (call.output_tokens ?? 0))} tokens`}
                        </td>
                        <td className="py-3 text-right whitespace-nowrap">{formatCount(call.latency_ms)} ms</td>
                        <td className="py-3 text-right">
                          <span className={`rounded-full border px-2 py-0.5 text-xs font-medium ${
                            call.success ? "text-foreground" : PROBLEM_TEXT
                          }`}>
                            {call.cached ? "Reused" : call.success ? "Done" : "Failed"}
                          </span>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
            {calls.length > SHORT_LIST ? (
              <Button
                type="button"
                variant="ghost"
                className="mt-4"
                onClick={() => setShowAll((value) => !value)}
              >
                {showAll ? "Show less" : `Show all ${calls.length}`}
              </Button>
            ) : null}
          </UsageCard>
        </>
      )}
    </div>
  );
}

function Breakdown({ title, rows }: { title: string; rows: Record<string, SpendBucket> }) {
  const entries = Object.entries(rows).sort((left, right) => right[1].calls - left[1].calls);
  const largest = entries[0]?.[1].calls ?? 1;
  return (
    <UsageCard>
      <h2 className="mb-5 text-base font-semibold">{title}</h2>
      {entries.length === 0 ? (
        <p className="text-muted-foreground text-sm">Nothing to show in this period.</p>
      ) : (
        <div className="space-y-4">
          {entries.map(([name, bucket]) => (
            <div key={name} className="grid gap-2 sm:grid-cols-[minmax(120px,0.45fr)_1fr_auto] sm:items-center">
              <span className="truncate text-sm font-medium capitalize">{serviceName(name)}</span>
              <div className="bg-muted h-2 overflow-hidden rounded-full">
                <div
                  className="bg-primary h-full rounded-full"
                  style={{ width: `${Math.max(4, (bucket.calls / largest) * 100)}%` }}
                />
              </div>
              <span className="text-muted-foreground text-right text-xs">
                {formatCount(bucket.calls)} requests · {sourceLabel(bucket.source)}
              </span>
            </div>
          ))}
        </div>
      )}
    </UsageCard>
  );
}
