import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, Loader, PageHeader, Select, Stack } from "../design-system";

type Run = components["schemas"]["Run"];

function isLocalOrigin(hostname: string): boolean {
  const host = hostname.toLowerCase().replace(/\.$/, "");
  return host === "localhost" || host.endsWith(".localhost") || /^127(?:\.\d{1,3}){3}$/.test(host) || host === "[::1]";
}

export function RunTerminal() {
  const local = isLocalOrigin(window.location.hostname);
  const [runs, setRuns] = useState<Run[]>();
  const [selected, setSelected] = useState("");
  const [opening, setOpening] = useState(false);
  const [error, setError] = useState("");
  const [opened, setOpened] = useState(false);

  useEffect(() => {
    if (!local) return;
    const controller = new AbortController();
    async function load() {
      try {
        const response = await fetch("/api/v1/runs", { signal: controller.signal });
        if (!response.ok) throw new Error("Could not load active runs.");
        const list: components["schemas"]["RunList"] = await response.json();
        setRuns(list.runs);
        setSelected(list.runs[0]?.id ?? "");
      } catch (err) {
        if (!controller.signal.aborted) setError(err instanceof Error ? err.message : "Could not load active runs.");
      }
    }
    void load();
    return () => controller.abort();
  }, [local]);

  async function open() {
    setOpening(true);
    setError("");
    setOpened(false);
    try {
      const response = await fetch(`/api/v1/runs/${encodeURIComponent(selected)}/terminal`, { method: "POST" });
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

  return <Stack>
    <PageHeader title="Run terminal" />
    {!local && <Banner tone="idle">Open the panel on the host machine to use a run terminal.</Banner>}
    {local && runs === undefined && !error && <Loader label="Loading runs" />}
    {local && runs?.length === 0 && <Banner tone="idle">No active runs.</Banner>}
    {local && runs && runs.length > 0 && <>
      <Select label="Run" options={runs.map((run) => ({ value: run.id, label: run.title || run.id }))}
        value={selected} onChange={(id) => { setSelected(id); setOpened(false); setError(""); }} />
      <Button onClick={() => void open()} loading={opening}>Open host terminal</Button>
    </>}
    {opened && <Banner tone="idle">Opened the terminal on the host.</Banner>}
    {error && <Banner tone="bad">{error}</Banner>}
  </Stack>;
}
