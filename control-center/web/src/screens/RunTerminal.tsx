import { isLocalOrigin } from "../api/localOrigin";
import { useState } from "react";
import { Banner, Button, Panel, Row, Stack } from "../design-system";

export function RunTerminal({ id }: { id: string }) {
  const local = isLocalOrigin(window.location.hostname);
  const [opening, setOpening] = useState(false);
  const [error, setError] = useState("");
  const [opened, setOpened] = useState(false);

  async function open() {
    setOpening(true);
    setError("");
    setOpened(false);
    try {
      const response = await fetch(`/api/v1/runs/${encodeURIComponent(id)}/terminal`, { method: "POST" });
      if (!response.ok) {
        const body: { message?: string } = await response.json();
        throw new Error(body.message || "Could not open a terminal.");
      }
      setOpened(true);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not open a terminal.");
    } finally {
      setOpening(false);
    }
  }

  return <Panel title="Feature terminal"><Stack>
    {local ? <Row><Button onClick={() => void open()} loading={opening}>Open host terminal</Button></Row>
      : <Banner tone="idle">Open the panel on the host machine to use the feature terminal.</Banner>}
    {opened && <Banner tone="idle">Opened the terminal in the selected feature worktree.</Banner>}
    {error && <Banner tone="bad">{error}</Banner>}
  </Stack></Panel>;
}
