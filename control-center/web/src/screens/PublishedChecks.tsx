import type { ApiError } from "../api/client";
import { Banner, Button, DataTable, KeyValue, Link, Loader, Mono, Panel, Pill, Stack, Text, Timestamp } from "../design-system";
import { checksWord, checkWord, countsWord, failingChecks, type ChangeCheck, type RunChecks } from "./changeChecks";
import { shortSha } from "./runWords";

function requiredWord(check: ChangeCheck): string {
  if (check.mayFail) return "Allowed to fail";
  return check.required === undefined ? "Not stated" : check.required ? "Required" : "Optional";
}

/** What the project's CI says about the published change: every check of that exact revision, with its link. */
export function PublishedChecks({ checks, error, refreshing, onRefresh, onRework }: {
  checks?: RunChecks;
  error?: ApiError;
  refreshing: boolean;
  onRefresh(): void;
  onRework(): void;
}) {
  const word = checksWord(checks?.checksState);
  const counts = countsWord(checks?.counts);
  const moved = checks?.changeHeadSha && checks.changeHeadSha !== checks.headSha;
  return <Panel title="Checks on the published change" actions={<>
    <Button size="sm" loading={refreshing} onClick={onRefresh}>Read checks again</Button>
    {failingChecks(checks).length > 0 && <Button size="sm" onClick={onRework}>Rework with these…</Button>}
  </>}>
    <Stack>
      {error && <Banner tone="bad" detail={error.detail}>{checks ? "Showing the checks as last read. " : ""}{error.message}</Banner>}
      {!checks && !error && <Loader label="Reading the change's checks" />}
      {checks && <>
        <KeyValue items={[
          { label: "Result", value: <><Pill tone={word.tone}>{word.word}</Pill>{counts ? ` ${counts}` : ""}</> },
          { label: "Revision", value: <Mono>{shortSha(checks.headSha)}</Mono>, data: true },
          { label: "Read", value: <Timestamp value={checks.readAt} /> },
        ]} />
        {checks.unavailable && <Banner tone="wait" detail={checks.unavailable.message}>
          {checks.unavailable.kind === "rate_limited" ? "The forge limits requests now, so the checks are unknown. They are read again in a minute."
            : checks.unavailable.kind === "auth" ? "The forge CLI's login may not read checks, so they are unknown."
              : "The forge did not say how the checks stand, so they are unknown."}
        </Banner>}
        {moved && <Banner tone="wait">Someone pushed to the change after the run published it. These are the checks of the published revision, not of {shortSha(checks.changeHeadSha)}.</Banner>}
        {checks.checks.length > 0 && <DataTable<ChangeCheck> label="Check results" density="compact" rows={checks.checks} columns={[
          { key: "name", label: "Check", render: row => <Stack gap={1}>
            {row.url ? <Link href={row.url}>{row.name}</Link> : <Text as="span">{row.name}</Text>}
            {(row.group || row.detail) && <Text as="span" variant="small">{[row.group, row.detail].filter(Boolean).join(" · ")}</Text>}
          </Stack> },
          { key: "changeCheckState", label: "Result", render: row => { const state = checkWord(row); return <Pill tone={state.tone}>{state.word}</Pill>; } },
          { key: "required", label: "To merge", hideBelow: "narrow", render: requiredWord },
        ]} />}
        {checks.checksState === "none" && <Text variant="muted">The forge reports no check for this revision. The project may have no CI for it, or it has not started yet.</Text>}
      </>}
    </Stack>
  </Panel>;
}
