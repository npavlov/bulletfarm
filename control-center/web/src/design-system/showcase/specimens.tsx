/*
 * Every component in the states it can be in. The showcase renders each
 * specimen twice, in a Night and a Day scope. Example data only.
 */
import { useId, useState, type ReactNode } from "react";
import {
  AppShell,
  Banner,
  Button,
  Checkbox,
  ConfirmDialog,
  Count,
  DataTable,
  Dialog,
  Divider,
  EmptyState,
  Field,
  Freshness,
  Grid,
  IconButton,
  KeyValue,
  Loader,
  LogView,
  Logo,
  Menu,
  Meter,
  Mono,
  PageHeader,
  Panel,
  Pill,
  PixelIcon,
  pixelIconNames,
  Row,
  RunCard,
  RunTypeCard,
  SegmentBar,
  Stepper,
  SegmentedControl,
  Select,
  Stack,
  Stat,
  Switch,
  TabPanel,
  Tabs,
  TextField,
  ThemeToggle,
  Toast,
  useToast,
  type DataTableColumn,
} from "..";
import { actionsMoreSpecimens } from "./specimens-actions-more";
import { chartSpecimens } from "./specimens-chart";
import { contentSpecimens } from "./specimens-content";
import { feedbackMoreSpecimens } from "./specimens-feedback-more";
import { productSpecimens } from "./specimens-product";
import { runsSpecimens } from "./specimens-runs";
import { stepperSpecimens } from "./specimens-stepper";
import { terminalSpecimens } from "./specimens-terminal";
import { shellSpecimens } from "./specimens-shell";

export interface Specimen {
  name: string;
  note: string;
  render: () => ReactNode;
}

interface UnitRow {
  id: string;
  role: string;
  tier: string;
  state: "ok" | "wait" | "bad" | "idle";
  word: string;
  tokens: number;
}

const unitRows: UnitRow[] = [
  { id: "u0", role: "Architect", tier: "strong", state: "ok", word: "planned", tokens: 21904 },
  { id: "u1", role: "Hand 1 · api", tier: "cheap", state: "ok", word: "passed", tokens: 58310 },
  { id: "u2", role: "Hand 2 · web", tier: "cheap", state: "wait", word: "running", tokens: 44102 },
  { id: "u3", role: "Hand 3 · tests", tier: "cheap", state: "idle", word: "queued", tokens: 0 },
];

const unitColumns: DataTableColumn<UnitRow>[] = [
  { key: "role", label: "Role", sortable: true },
  { key: "tier", label: "Tier" },
  { key: "state", label: "State", render: (r) => <Pill tone={r.state}>{r.word}</Pill>, sortValue: (r) => r.word },
  {
    key: "tokens",
    label: "Tokens",
    numeric: true,
    sortable: true,
    render: (r) => r.tokens.toLocaleString("en-US"),
  },
];

function SwitchDemo() {
  const [on, setOn] = useState(true);
  return (
    <Stack>
      <Switch label="Review new merge requests" checked={on} onChange={setOn} />
      <Switch label="Post comments" />
      <Switch label="Remote terminal" disabled />
      <Switch label="Automatic mode" defaultChecked disabled />
    </Stack>
  );
}

function TabPanelDemo() {
  const id = useId();
  const [view, setView] = useState("plan");
  return (
    <Stack gap={2}>
      <Tabs
        label="Panel pairing"
        variant="secondary"
        value={view}
        onChange={setView}
        panelId={(tab) => `${id}-${tab}`}
        items={[
          { id: "plan", label: "Plan" },
          { id: "units", label: "Units" },
        ]}
      />
      <TabPanel id={`${id}-${view}`}>
        <span>{view === "plan" ? "The plan, shown by its tab." : "The units, shown by their tab."}</span>
      </TabPanel>
    </Stack>
  );
}

function DialogDemo() {
  const [open, setOpen] = useState(false);
  const [large, setLarge] = useState(false);
  const [confirm, setConfirm] = useState(false);
  return (
    <Row>
      <Button onClick={() => setOpen(true)}>Open dialog</Button>
      <Button onClick={() => setLarge(true)}>Open large dialog</Button>
      <Dialog
        open={large}
        size="lg"
        onClose={() => setLarge(false)}
        title="ANSWER QUESTIONS"
        actions={
          <>
            <Button onClick={() => setLarge(false)}>Cancel</Button>
            <Button tone="primary" onClick={() => setLarge(false)}>
              Submit answers
            </Button>
          </>
        }
      >
        <TextField label="Question 1. Keep the 100-item limit when a filter is set?" type="multiline" rows={3} placeholder="Yes, keep it" />
      </Dialog>
      <Button tone="danger" onClick={() => setConfirm(true)}>
        Abort run
      </Button>
      <Dialog
        open={open}
        onClose={() => setOpen(false)}
        title="EDIT AUTOMATION"
        actions={
          <>
            <Button onClick={() => setOpen(false)}>Cancel</Button>
            <Button tone="primary" onClick={() => setOpen(false)}>
              Save automation
            </Button>
          </>
        }
      >
        <TextField label="Repository" data defaultValue="acme/storefront" hint="owner/name on the forge" />
        <TextField label="Path filter" data placeholder="src/**" />
      </Dialog>
      <ConfirmDialog
        open={confirm}
        tone="danger"
        title="ABORT RUN 0413?"
        confirmLabel="Abort run"
        onConfirm={() => setConfirm(false)}
        onCancel={() => setConfirm(false)}
      >
        The three hands stop now. The worktree and the plan are kept, so the run can be dispatched again.
      </ConfirmDialog>
    </Row>
  );
}

function ToastDemo() {
  const toast = useToast();
  return (
    <Stack>
      <Toast tone="ok" onDismiss={() => undefined}>
        Code Review automation for acme/storefront enabled.
      </Toast>
      <Toast tone="bad" onDismiss={() => undefined}>
        Gate failed on run 0414: tests did not pass.
      </Toast>
      <Toast tone="idle">Plan saved to specs/passwordless-sign-in.md.</Toast>
      <Row>
        <Button size="sm" onClick={() => toast.show("ok", "Plan approved. Three hands are starting.")}>
          Show a toast
        </Button>
      </Row>
    </Stack>
  );
}

const core: Specimen[] = [
  {
    name: "ThemeToggle",
    note: "Night / Day for the whole app. Sets data-theme on the root element, so it switches the page around these frames.",
    render: () => <ThemeToggle />,
  },
  {
    name: "Button",
    note: "Tones primary, secondary, danger, ghost; sizes sm, md, lg; loading and disabled. One primary per view. With href it navigates and says so when it opens a new tab.",
    render: () => (
      <Stack>
        <Row>
          <Button tone="primary">Approve plan</Button>
          <Button>Open worktree</Button>
          <Button tone="danger">Abort run</Button>
          <Button tone="ghost">Details</Button>
        </Row>
        <Row>
          <Button size="sm">Retry gate</Button>
          <Button size="lg" tone="primary" icon="plus">
            Dispatch spec
          </Button>
          <Button tone="primary" loading>
            Dispatching
          </Button>
          <Button disabled>Approve plan</Button>
        </Row>
        <Row>
          <Button>A long label that wraps onto a second line when the screen is narrow</Button>
        </Row>
        <Row>
          <Button size="sm" href="#/runs/storefront-a91">Open</Button>
          <Button size="sm" href="#/runs/storefront-a91/design">Review design</Button>
          <Button tone="primary" href="https://example.invalid/storefront/pull/9">Open draft</Button>
          <Button size="sm" href="#/runs" disabled>Open</Button>
        </Row>
      </Stack>
    ),
  },
  {
    name: "IconButton",
    note: "A square button with a pixel icon. The label is required and becomes its name.",
    render: () => (
      <Row>
        <IconButton label="Copy run id" icon="copy" />
        <IconButton label="More actions" icon="more" tone="ghost" />
        <IconButton label="Add automation" icon="plus" tone="primary" />
        <IconButton label="Remove automation" icon="close" tone="danger" size="sm" />
        <IconButton label="Close" icon="close" size="lg" />
        <IconButton label="Refresh" icon="more" loading />
        <IconButton label="Remove" icon="close" disabled />
      </Row>
    ),
  },
  {
    name: "Field",
    note: "Label, hint and error around any control. kind=\"group\" names a control made of buttons.",
    render: () => (
      <Stack>
        <Field label="Forge" kind="group" hint="Where the repository lives.">
          <SegmentedControl
            label="Forge"
            options={[
              { value: "github", label: "GitHub" },
              { value: "gitlab", label: "GitLab" },
            ]}
          />
        </Field>
        <Field label="Run mode" kind="group" error="Choose a mode before dispatching." required>
          <SegmentedControl
            label="Run mode"
            options={[
              { value: "manual", label: "Manual" },
              { value: "auto", label: "Automatic" },
            ]}
          />
        </Field>
      </Stack>
    ),
  },
  {
    name: "TextField",
    note: "Text, number, search, date and multiline; data face for ids, paths and days; hint, error, disabled.",
    render: () => (
      <Stack>
        <TextField label="Repository" data defaultValue="acme/storefront" hint="owner/name on the forge" />
        <TextField label="Path filter" data placeholder="src/**" />
        <TextField label="Daily budget" defaultValue="two million" error="Enter a number of tokens, for example 2000000." />
        <TextField label="Hands" type="number" defaultValue="3" required />
        <TextField label="Search runs" type="search" placeholder="Search runs" labelHidden />
        <TextField label="From (UTC)" type="date" defaultValue="2026-12-01" max="2026-12-08" hint="First day included" />
        <TextField label="Notes for the architect" type="multiline" rows={3} placeholder="Anything the plan should know" />
        <TextField label="Worktree" data defaultValue="~/farm/worktrees/run-0413" disabled />
      </Stack>
    ),
  },
  {
    name: "Switch",
    note: "On/off that applies at once. The word on or off is always shown.",
    render: () => <SwitchDemo />,
  },
  {
    name: "SegmentedControl",
    note: "Two to four exclusive choices. Arrow keys move between them.",
    render: () => (
      <Stack>
        <SegmentedControl
          label="Run mode"
          options={[
            { value: "manual", label: "Manual" },
            { value: "auto", label: "Automatic" },
          ]}
        />
        <SegmentedControl
          label="Period"
          size="sm"
          defaultValue="week"
          options={[
            { value: "day", label: "Day" },
            { value: "week", label: "Week" },
            { value: "month", label: "Month" },
            { value: "all", label: "All", disabled: true },
          ]}
        />
        <SegmentedControl
          label="Forge"
          disabled
          options={[
            { value: "github", label: "GitHub" },
            { value: "gitlab", label: "GitLab" },
          ]}
        />
      </Stack>
    ),
  },
  {
    name: "Checkbox",
    note: "A yes/no saved with a form. Checked, indeterminate, error and disabled.",
    render: () => (
      <Stack gap={2}>
        <Checkbox label="Skip draft merge requests" defaultChecked />
        <Checkbox label="Review only these paths" hint="Set the globs below." />
        <Checkbox label="All authors" indeterminate />
        <Checkbox label="I have read the plan" error="Read the plan before approving it." />
        <Checkbox label="Post comments" disabled />
        <Checkbox label="Report-only" disabled defaultChecked />
      </Stack>
    ),
  },
  {
    name: "Select",
    note: "One choice from more than four. Native, so it works with every keyboard and screen reader.",
    render: () => (
      <Stack>
        <Select
          label="Repository"
          placeholder="Choose a repository"
          options={[
            { value: "storefront", label: "acme/storefront" },
            { value: "billing", label: "acme/billing-service" },
            { value: "docs", label: "acme/docs" },
            { value: "mobile", label: "acme/mobile-app" },
            { value: "infra", label: "acme/infra", disabled: true },
          ]}
        />
        <Select
          label="Tier"
          defaultValue="cheap"
          error="The strong tier has no model for this provider."
          options={[
            { value: "strong", label: "Strong" },
            { value: "cheap", label: "Cheap" },
          ]}
        />
        <Select label="Provider" disabled defaultValue="a" options={[{ value: "a", label: "Default provider" }]} />
      </Stack>
    ),
  },
  {
    name: "Pill",
    note: "The state vocabulary: ok, wait, bad, idle. Always a word.",
    render: () => (
      <Row gap={2}>
        <Pill tone="ok">harvested</Pill>
        <Pill tone="ok">merged</Pill>
        <Pill tone="wait">running</Pill>
        <Pill tone="wait">awaiting approval</Pill>
        <Pill tone="bad">gate failed</Pill>
        <Pill tone="bad">over budget</Pill>
        <Pill tone="idle">queued</Pill>
        <Pill tone="idle">report-only</Pill>
        <Pill tone="ok" form="letter">added</Pill>
        <Pill tone="bad" form="letter">deleted</Pill>
      </Row>
    ),
  },
  {
    name: "Count",
    note: "A small number on a tab or a row.",
    render: () => (
      <Row gap={2}>
        <Count value={3} label="runs" />
        <Count value={42} />
        <Count value={1500} />
        <Count value={0} />
      </Row>
    ),
  },
  {
    name: "Stat",
    note: "One figure with its label, unit and note.",
    render: () => (
      <Grid min="sm">
        <Stat label="Spent today" value="1,204,880" unit="tok" note="61% of the daily budget" />
        <Stat label="Runs harvested" value="12" note="this week" />
        <Stat label="Reviews posted" value="37" />
      </Grid>
    ),
  },
  {
    name: "Meter",
    note: "Budget against its limit. Within budget, close to limit from 80%, over budget at 100%.",
    render: () => (
      <Stack>
        <Meter label="Run 0412" value={184220} max={400000} unit="tok" />
        <Meter label="Today" value={1704880} max={2000000} unit="tok" />
        <Meter label="Code Review, this week" value={910400} max={800000} unit="tok" />
      </Stack>
    ),
  },
  {
    name: "SegmentBar",
    note: "A run's units, one segment each. The summary in words is its accessible name.",
    render: () => (
      <Stack>
        <SegmentBar segments={["ok", "ok", "wait", "idle", "idle"]} />
        <SegmentBar segments={["ok", "bad"]} />
        <SegmentBar segments={["ok", "ok", "ok", "ok", "ok", "ok", "ok", "ok", "ok", "ok", "ok", "ok"]} />
      </Stack>
    ),
  },
  {
    name: "KeyValue",
    note: "Label and value pairs. Stacks on a phone.",
    render: () => (
      <KeyValue
        items={[
          { label: "Run", value: "run 0413", data: true },
          { label: "Spec", value: <Mono>specs/passwordless-sign-in.md</Mono> },
          { label: "Mode", value: "Manual: waits for approval after the plan" },
          { label: "Started", value: "14:02 · 18 min ago", data: true },
          { label: "State", value: <Pill tone="wait">awaiting approval</Pill> },
        ]}
      />
    ),
  },
  {
    name: "Mono",
    note: "Ids, paths and commands. Inline, or a block with a copy button that scrolls inside itself.",
    render: () => (
      <Stack>
        <span>
          Worktree at <Mono>~/farm/worktrees/run-0413</Mono>
        </span>
        <Mono variant="block" label="Command">
          bulletfarm dispatch specs/passwordless-sign-in.md --mode manual --rig storefront --budget 400000
        </Mono>
      </Stack>
    ),
  },
  {
    name: "DataTable",
    note: "Sortable columns, numbers right-aligned in the data face, compact density, empty state with an action, a toolbar, loading, a column hidden on phones, prose columns that wrap, and a table with many columns whose short text wraps instead of overlapping. Scrolls inside itself.",
    render: () => (
      <Stack>
        <DataTable label="Units of run 0413" columns={unitColumns} rows={unitRows} />
        <DataTable label="Units, compact" columns={unitColumns} rows={unitRows.slice(0, 2)} density="compact" />
        <DataTable label="Units of a new run" columns={unitColumns} rows={[]} empty="No units yet: the plan is being written." />
        <DataTable
          label="Units, filtered"
          columns={unitColumns.map((column) => (column.key === "tier" ? { ...column, hideBelow: "narrow" as const } : column))}
          rows={[]}
          density="compact"
          toolbar={<Pill tone="idle">toolbar slot: a FilterBar</Pill>}
          empty="No units match these filters."
          emptyAction={<Button size="sm">Clear filters</Button>}
        />
        <DataTable label="Units loading" columns={unitColumns} rows={[]} loading />
        <DataTable
          label="Checks with wrapping prose"
          density="compact"
          columns={[
            { key: "name", label: "Check" },
            { key: "detail", label: "Message", wrap: true },
            { key: "fix", label: "Suggested fix", wrap: true },
          ]}
          rows={[
            {
              id: "effort",
              name: "role effort",
              detail: "every role starts with an explicit model and effort: tier-strong high x5, tier-standard high x11, tier-cheap medium x3, and one role without an effort",
              fix: "Set an effort for that role in providers.toml, then run the checks again.",
            },
          ]}
        />
        <DataTable
          label="Runs with many columns"
          density="compact"
          columns={[
            { key: "state", label: "State", render: () => <Pill tone="wait">Implementing</Pill> },
            { key: "name", label: "Run", wrap: "narrow" },
            {
              key: "stage",
              label: "Stage",
              render: () => (
                <Stepper
                  label="Stages of checkout-recovery"
                  density="compact"
                  steps={[
                    { id: "design", label: "Design", state: "done", detail: "revision 2" },
                    { id: "approval", label: "Approval", state: "done" },
                    { id: "implement", label: "Implement", state: "current", detail: "3/5 units" },
                    { id: "test", label: "Test", state: "pending" },
                    { id: "integrate", label: "Integrate", state: "pending" },
                    { id: "draft", label: "Draft", state: "pending" },
                  ]}
                />
              ),
            },
            { key: "waiting", label: "Waiting for", wrap: "narrow" },
            { key: "updated", label: "Updated", hideBelow: "medium" },
          ]}
          rows={[
            { id: "sf-a41", name: "checkout-recovery", waiting: "Security is writing checkout-recovery; Backend is writing receipt-emails", updated: "2 min ago" },
          ]}
        />
      </Stack>
    ),
  },
  {
    name: "Tabs",
    note: "Primary for the app's sections, secondary inside a view, scroll for many run views on one line. Arrow keys move between tabs.",
    render: () => (
      <Stack>
        <Tabs
          label="Sections"
          items={[
            { id: "runs", label: "Runs", count: 3 },
            { id: "witness", label: "Code Review" },
            { id: "guzzoline", label: "Guzzoline" },
            { id: "automations", label: "Automations" },
          ]}
        />
        <Tabs
          label="Run 0413"
          variant="secondary"
          defaultValue="units"
          items={[
            { id: "plan", label: "Plan" },
            { id: "units", label: "Units", count: 4 },
            { id: "diff", label: "Diff" },
            { id: "tokens", label: "Tokens" },
          ]}
        />
        <Tabs
          label="Run storefront-a91"
          variant="secondary"
          overflow="scroll"
          defaultValue="verification"
          items={[
            { id: "progress", label: "Progress" },
            { id: "questions", label: "Questions", count: 3 },
            { id: "design", label: "Design & approval" },
            { id: "verification", label: "Verification", count: 1 },
            { id: "changes", label: "Changed files" },
            { id: "tokens", label: "Tokens" },
            { id: "environment", label: "Local build" },
            { id: "qa", label: "QA" },
            { id: "feedback", label: "Draft & feedback" },
            { id: "terminal", label: "Terminal" },
          ]}
        />
        <TabPanelDemo />
      </Stack>
    ),
  },
  {
    name: "Panel",
    note: "The one container: plain, or titled with actions. Panels do not nest.",
    render: () => (
      <Stack>
        <Panel title="PLAN" actions={<Button size="sm" tone="primary">Approve plan</Button>}>
          <span>Three hands: api, web, tests. No migration is needed, so no schema hand.</span>
        </Panel>
        <Panel>
          <span>A plain panel without a title.</span>
        </Panel>
      </Stack>
    ),
  },
  {
    name: "PageHeader",
    note: "The view's title in the display face, its actions on the right. A resource adds back, a trail, its state, a meta line and freshness.",
    render: () => (
      <Stack gap={5}>
        <PageHeader title="RUNS" actions={<Button tone="primary">Dispatch spec</Button>} />
        <PageHeader
          title="checkout-coupons"
          titleFace="text"
          back={{ label: "Runs", href: "#/runs" }}
          breadcrumb={[{ label: "Runs", href: "#/runs" }, { label: "Feature" }, { label: "checkout-coupons" }]}
          status={<Pill tone="wait">Awaiting approval</Pill>}
          meta={<span>Feature · Full · Manual approval · storefront-a91 · specs/checkout-coupons · target main @ f0d67ba</span>}
          freshness={<Freshness state="live" at={new Date("2026-12-08T14:02:31")} onRefresh={() => undefined} />}
          actions={
            <>
              <Button tone="primary" href="#/runs/storefront-a91/design">Review design</Button>
              <Menu label="More actions for checkout-coupons" items={[{ id: "abort", label: "Abort run…", tone: "danger", onSelect: () => undefined }]} />
            </>
          }
        />
      </Stack>
    ),
  },
  {
    name: "Stack, Row, Grid, Divider",
    note: "The layout primitives screens may use. Gaps from the space scale. Divider separates groups.",
    render: () => (
      <Stack gap={4}>
        <Row gap={2}>
          <Pill tone="idle">row</Pill>
          <Pill tone="idle">gap 2</Pill>
          <Pill tone="idle">wraps</Pill>
        </Row>
        <Divider />
        <Grid min="sm" gap={3}>
          <Stat label="Grid" value="1" />
          <Stat label="Columns" value="2" />
          <Stat label="Fit" value="3" />
        </Grid>
      </Stack>
    ),
  },
  {
    name: "AppShell",
    note: "The frame of every screen: mark, name, where the panel works (city and rig), sections, theme, an optional banner, then the view.",
    render: () => (
      <AppShell
        defaultActive="runs"
        context={[{ label: "City", value: "north" }, { label: "Rig", value: "widgets", href: "#/showcase" }]}
        tabs={[
          { id: "runs", label: "Runs", count: 3 },
          { id: "witness", label: "Code Review" },
          { id: "automations", label: "Automations" },
        ]}
        banner={<Banner tone="idle">Connected from another device.</Banner>}
      >
        <PageHeader title="RUNS" />
      </AppShell>
    ),
  },
  {
    name: "EmptyState",
    note: "What a view shows before it has anything, and the first action.",
    render: () => (
      <EmptyState title="NO CODE REVIEW AUTOMATIONS" icon="witness" action={<Button tone="primary">New automation</Button>}>
        An automation tells Code Review which repository to follow and which merge requests to review. Create one to
        start automatic review.
      </EmptyState>
    ),
  },
  {
    name: "Banner",
    note: "A standing condition: wait, bad, idle. Events that pass are toasts. Compact, with a title and meta, it is a run's one-line Next: what happens or what failed, who acts, one action, and a failed gate's output behind an inline disclosure.",
    render: () => (
      <Stack>
        <Banner tone="idle">Connected from another device. The terminal is available on the host only.</Banner>
        <Banner tone="wait">Daily budget is 85% used.</Banner>
        <Banner tone="bad" action={<Button size="sm">Retry</Button>}>
          The supervisor is not running. Start it with gc start.
        </Banner>
        <Banner density="compact" tone="wait" title="Next" meta="Advances: You: approve it or send it back · recorded 4 min ago" action={<Button size="sm">Review design</Button>}>
          The reviewed design waits for your approval.
        </Banner>
        <Banner density="compact" tone="idle" title="Next" meta="Advances: Architect">
          The Architect is writing the design.
        </Banner>
        <Banner density="compact" tone="bad" title="Failed" meta="Advances: You: fix the cause, then abort the run and dispatch the spec again · failed 1 h ago"
          action={<Button size="sm">Abort run…</Button>} detailLabel="Gate error, attempt 3"
          detail={<LogView label="Gate output, attempt 3" wrap maxLines={6} lines={["== services/api", "ok  example.invalid/api 1.2s", "final gate unavailable: forge repository is not set"]} />}>
          Integrate failed after 3 of 3 attempts: final gate unavailable: forge repository is not set
        </Banner>
      </Stack>
    ),
  },
  {
    name: "Loader",
    note: "Three pixels in steps; still under reduced motion.",
    render: () => (
      <Stack>
        <span>
          Saving <Loader label="Saving the automation" />
        </span>
        <Loader variant="block" label="Loading runs" />
      </Stack>
    ),
  },
  {
    name: "Dialog, ConfirmDialog",
    note: "A modal window in md or lg; the confirm dialog names the thing and the consequence. Escape closes.",
    render: () => <DialogDemo />,
  },
  {
    name: "Toast",
    note: "Something that just happened: ok, bad, idle. Failures stay until dismissed.",
    render: () => <ToastDemo />,
  },
  {
    name: "Logo",
    note: "Mark, lockup and favicon from brand/, at whole-number scales. The lockup's first word follows the text colour.",
    render: () => (
      <Row align="end">
        <Logo variant="lockup" scale={2} />
        <Logo variant="mark" scale={2} />
        <Logo variant="mark" />
        <Logo variant="favicon" />
      </Row>
    ),
  },
  {
    name: "PixelIcon",
    note: "Named icons from brand/, coloured from tokens. Track icons keep their brand colour; the rest follow the text.",
    render: () => (
      <Stack>
        <Row>
          {pixelIconNames.map((name) => (
            <PixelIcon key={name} name={name} size="lg" label={name} />
          ))}
        </Row>
        <Row>
          <PixelIcon name="architect" size="sm" />
          <PixelIcon name="architect" size="md" />
          <PixelIcon name="architect" size="lg" />
        </Row>
      </Stack>
    ),
  },
  {
    name: "RunTypeCard",
    note: "Illustrated Feature, AI Manual QA, and Code Review choices, with selected and disabled states; automation choices add their trigger.",
    render: () => (
      <Stack>
        <Grid min="sm">
          <RunTypeCard kind="feature" description="Plan and implement one specification." result="A draft pull or merge request." selected />
          <RunTypeCard kind="qa" description="Exercise a finished feature against its acceptance criteria." result="A hands-on QA report." />
          <RunTypeCard kind="review" description="Review one pull or merge request through an existing automation." result="Verified review findings." disabled />
        </Grid>
        <Grid min="sm">
          <RunTypeCard kind="review" description="Reviews eligible pull and merge requests." trigger="A new or updated PR/MR matches the filters." result="Findings, posted or recorded." />
          <RunTypeCard kind="qa" description="Tests the finished feature hands-on." trigger="A draft PR/MR becomes ready for review." result="A QA report on the run." />
        </Grid>
      </Stack>
    ),
  },
  {
    name: "RunCard",
    note: "One run in a list: title, id, crew, tokens, state and units.",
    render: () => (
      <Stack>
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
          actions={<Button size="sm" tone="primary">Review plan</Button>}
        />
        <RunCard
          title="Rate limit the public API so that a single client cannot exhaust the shared worker pool"
          runId="run 0414"
          crew="1 hand, whole spec"
          tokens={96310}
          tone="bad"
          status="gate failed"
          segments={["ok", "bad"]}
        />
      </Stack>
    ),
  },
];

const added: Specimen[] = [
  ...actionsMoreSpecimens,
  ...feedbackMoreSpecimens,
  ...contentSpecimens,
  ...chartSpecimens,
  ...productSpecimens,
  ...runsSpecimens,
  ...stepperSpecimens,
  ...terminalSpecimens,
  ...shellSpecimens,
];

/** Where each added specimen sits: after the named one, so the page reads by group. */
const placeAfter: Record<string, string> = {
  Link: "IconButton",
  Menu: "Link",
  TagInput: "Select",
  Chart: "DataTable",
  Markdown: "Mono",
  Diff: "Markdown",
  LogView: "Diff",
  TerminalView: "LogView",
  ChangeTree: "Diff",
  Tooltip: "Banner",
  Skeleton: "Loader",
  PlanView: "RunCard",
  PairDevice: "RunTypeCard",
  Text: "PageHeader",
  FilterBar: "Text",
  Timestamp: "Skeleton",
  Freshness: "Timestamp",
  Stepper: "SegmentBar",
  Disclosure: "Freshness",
  ErrorBoundary: "Disclosure",
};

function arrange(base: Specimen[], extra: Specimen[]): Specimen[] {
  const out = [...base];
  let pending = [...extra];
  // An anchor may itself be an added specimen, so place in passes until nothing moves.
  while (pending.length > 0) {
    const waiting = pending.filter((specimen) => {
      const anchor = out.findIndex((s) => s.name === placeAfter[specimen.name]);
      if (anchor < 0) return true;
      out.splice(anchor + 1, 0, specimen);
      return false;
    });
    if (waiting.length === pending.length) {
      out.push(...waiting);
      break;
    }
    pending = waiting;
  }
  return out;
}

/** Every component, in inventory order. */
export const specimens: Specimen[] = arrange(core, added);
