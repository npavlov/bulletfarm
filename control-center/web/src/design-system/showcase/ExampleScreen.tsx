/*
 * A whole screen of the control center, assembled only from the design
 * system: the reference for how screens compose. The screen sets layout and
 * nothing else. Example data.
 */
import { useState } from "react";
import {
  AppShell,
  Banner,
  Button,
  DataTable,
  Grid,
  Meter,
  Mono,
  PageHeader,
  Panel,
  Pill,
  RunCard,
  SegmentedControl,
  Stat,
  Tabs,
  ToastProvider,
  type DataTableColumn,
} from "..";

interface Unit {
  id: string;
  role: string;
  tier: string;
  state: "ok" | "idle";
  word: string;
  tokens: number;
}

const units: Unit[] = [
  { id: "architect", role: "Architect", tier: "strong", state: "ok", word: "planned", tokens: 21904 },
  { id: "hand-1", role: "Hand 1 · api", tier: "cheap", state: "idle", word: "queued", tokens: 0 },
  { id: "hand-2", role: "Hand 2 · web", tier: "cheap", state: "idle", word: "queued", tokens: 0 },
  { id: "hand-3", role: "Hand 3 · tests", tier: "cheap", state: "idle", word: "queued", tokens: 0 },
];

const columns: DataTableColumn<Unit>[] = [
  { key: "role", label: "Role" },
  { key: "tier", label: "Tier" },
  { key: "state", label: "State", render: (u) => <Pill tone={u.state}>{u.word}</Pill> },
  { key: "tokens", label: "Tokens", numeric: true, render: (u) => u.tokens.toLocaleString("en-US") },
];

export function ExampleScreen() {
  const [mode, setMode] = useState<"manual" | "auto">("manual");
  const [runTab, setRunTab] = useState("units");
  return (
    <ToastProvider>
      <AppShell
        defaultActive="runs"
        context={[{ label: "City", value: "north" }, { label: "Rig", value: "widgets" }]}
        onNavigate={(id) => {
          if (id !== "runs") window.location.hash = "#/showcase";
        }}
        tabs={[
          { id: "runs", label: "Runs", count: 3 },
          { id: "witness", label: "Code Review" },
          { id: "guzzoline", label: "Guzzoline" },
          { id: "automations", label: "Automations" },
        ]}
        banner={<Banner tone="idle">Connected from another device. The terminal is available on the host only.</Banner>}
      >
        <PageHeader
          title="RUNS"
          actions={
            <>
              <SegmentedControl
                label="Run mode"
                value={mode}
                onChange={setMode}
                options={[
                  { value: "manual", label: "Manual" },
                  { value: "auto", label: "Automatic" },
                ]}
              />
              <Button tone="primary">Dispatch spec</Button>
            </>
          }
        />
        <Grid min="sm">
          <Stat label="Spent today" value="1,204,880" unit="tok" note="61% of the daily budget" />
          <Stat label="Runs in motion" value="2" note="1 awaiting approval" />
          <Stat label="Reviews posted" value="37" note="this week" />
        </Grid>
        <Grid min="lg">
          <Panel title="RUNS">
            <RunCard
              title="Export invoices as CSV"
              runId="run 0412"
              crew="Architect + 3 hands"
              tokens={184220}
              tone="ok"
              status="harvested"
              segments={["ok", "ok", "ok", "ok"]}
            />
            <RunCard
              title="Passwordless sign-in"
              runId="run 0413"
              crew="plan written to spec"
              tokens={21904}
              tone="wait"
              status="awaiting approval"
              nextAction={{ currentStep: "Design review", waitingFor: "Operator approval", advanceBy: "Approve or revise the reviewed plan" }}
              segments={["ok", "wait", "idle", "idle", "idle"]}
            />
            <RunCard
              title="Rate limit the public API"
              runId="run 0414"
              crew="1 hand, whole spec"
              tokens={96310}
              tone="bad"
              status="gate failed"
              segments={["ok", "bad"]}
            />
          </Panel>
          <Panel title="RUN 0413" actions={<Button size="sm" tone="primary">Approve plan</Button>}>
            <Tabs
              label="Run 0413"
              variant="secondary"
              value={runTab}
              onChange={setRunTab}
              panelId={id => `example-run-${id}-panel`}
              items={[
                { id: "plan", label: "Plan" },
                { id: "units", label: "Units", count: 4 },
                { id: "diff", label: "Diff" },
              ]}
            />
            <div role="tabpanel" id={`example-run-${runTab}-panel`} aria-labelledby={`example-run-${runTab}-panel-tab`}>
              {runTab === "units" && <>
                <DataTable label="Units of run 0413" density="compact" columns={columns} rows={units} />
                <Meter label="Run budget" value={21904} max={400000} unit="tok" />
              </>}
              {runTab === "plan" && <Mono variant="block" label="Spec">
                specs/passwordless-sign-in.md
              </Mono>}
              {runTab === "diff" && <Mono variant="block" label="Diff">+ const ready = true;</Mono>}
            </div>
          </Panel>
        </Grid>
      </AppShell>
    </ToastProvider>
  );
}
