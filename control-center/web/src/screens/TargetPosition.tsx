import type { ApiError } from "../api/client";
import { Banner, Button, KeyValue, Loader, Mono, Panel, Pill, Stack, Text, type KeyValueItem } from "../design-system";
import { shortSha } from "./runWords";
import { commits, type UpdateStatus } from "./updateStatus";

/** The files the run and the newer target commits both change, named as far as the read lists them. */
function sameFiles({ sameFileCount, sameFiles: files = [] }: UpdateStatus) {
  if (sameFileCount === undefined) return "Unknown";
  if (sameFileCount === 0) return "None";
  return <Stack gap={1}>
    {files.map(file => <Mono key={file}>{file}</Mono>)}
    {sameFileCount > files.length && <Text as="span" variant="small">and {sameFileCount - files.length} more</Text>}
  </Stack>;
}

/**
 * Where a finished run stands against its target branch, beside its verification: what was verified is the
 * published revision on the base it had then, not on the target as it is now. Offers the update that verifies both.
 */
export function TargetPosition({ status, error, refreshing, onRefresh, onUpdate }: {
  status?: UpdateStatus;
  error?: ApiError;
  refreshing: boolean;
  onRefresh(): void;
  onUpdate(): void;
}) {
  // A merged or closed change is not going to be updated: its position says nothing to act on.
  if (status && (status.changeState === "merged" || status.changeState === "closed_unmerged")) return null;
  const behind = status?.behind;
  const items: KeyValueItem[] = status && behind !== undefined ? [
    { label: "Position", value: behind === 0 ? <Pill tone="ok">{`Up to date with ${status.target}`}</Pill>
      : <Pill tone="wait">{`${commits(behind)} behind ${status.target}`}</Pill> },
    ...(status.verifiedBase ? [{ label: "Verified on", value: <>{status.target} @ <Mono>{shortSha(status.verifiedBase)}</Mono></> }] : []),
    ...(behind > 0 ? [{ label: "Files both change", value: sameFiles(status) }] : []),
  ] : [];
  return <Panel title="Target branch" actions={<>
    <Button size="sm" loading={refreshing} onClick={onRefresh}>Read target again</Button>
    {behind !== undefined && behind > 0 && status?.update.available && <Button size="sm" onClick={onUpdate}>Update and verify again…</Button>}
  </>}>
    <Stack>
      {error && <Banner tone="bad" detail={error.detail}>{status ? "Showing the position as last read. " : ""}{error.message}</Banner>}
      {!status && !error && <Loader label="Reading the target branch" />}
      {items.length > 0 && <KeyValue items={items} />}
      {status && behind === undefined && <Banner tone="wait" detail={status.behindUnknown}>Whether {status.target} has moved since this run was verified is unknown.</Banner>}
      {status && behind !== undefined && behind > 0 && <Text>The checks and the verification on this page belong to the older base. They do not say
        whether the change works with the newer commits on {status.target}.</Text>}
      {status && behind !== undefined && behind > 0 && !status.update.available &&
        <Text variant="muted">The run cannot be updated: {status.update.reason || "no reason was given"}.</Text>}
    </Stack>
  </Panel>;
}
