import { useState } from "react";
import { isLocalOrigin } from "../api/localOrigin";
import { Banner, Button, KeyValue, Panel, Row, Stack, Text, useToast } from "../design-system";
import { runPath, runRequest } from "./runApi";

/** A plain tmux window in the run's worktree, on the host only. Never served to another device. */
export function RunTerminal({ id, worktree }: { id: string; worktree?: string }) {
  const local = isLocalOrigin(window.location.hostname);
  const [opening, setOpening] = useState(false);
  const toast = useToast();

  async function open() {
    setOpening(true);
    try {
      await runRequest(runPath(id, "terminal"), { method: "POST" });
      toast.show("ok", "Opened a terminal in the feature worktree on the host.");
    } catch (err) {
      toast.show("bad", err instanceof Error ? err.message : "Could not open a terminal.");
    } finally {
      setOpening(false);
    }
  }

  return <Panel title="Terminal"><Stack>
    {local ? <>
      <Text variant="muted">Opens a tmux window in this run's worktree on the host machine.</Text>
      {worktree && <KeyValue items={[{ label: "Worktree", value: worktree, data: true }]} />}
      <Row><Button onClick={() => void open()} loading={opening}>Open terminal in worktree</Button></Row>
    </> : <Banner tone="idle">Open the panel on the host machine to use the feature terminal.</Banner>}
  </Stack></Panel>;
}
