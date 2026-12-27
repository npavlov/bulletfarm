import { useCallback, useEffect, useState, type ReactNode } from "react";
import { problem } from "../api/client";
import { useResource } from "../api/resource";
import type { components } from "../api/schema";
import { isLocalOrigin } from "../api/localOrigin";
import {
  Banner, Button, EmptyState, Freshness, Loader, LogView, Menu, Mono, PageHeader, Pill, Stack, TabPanel, Tabs, Text, Timestamp, useToast,
  type MenuItem, type TabItem,
} from "../design-system";
import { AbortRunDialog } from "./AbortRun";
import { PublishedChecks } from "./PublishedChecks";
import { failingChecks, harvestStep, harvestWord, useRunChecks } from "./changeChecks";
import { GateActions } from "./GateActions";
import { ManualQA, QAReworkDialog, StartManualQADialog } from "./ManualQA";
import { ReviewFeedback } from "./ReviewFeedback";
import { ReworkDialog } from "./ReworkRun";
import { RunAgents } from "./RunAgents";
import { RunChanges } from "./RunChanges";
import { RunDesign } from "./RunDesign";
import { RunEnvironment } from "./RunEnvironment";
import { RunProgress } from "./RunProgress";
import { ResumeRunDialog } from "./ResumeRun";
import { AnswerQuestionsDialog, RunQuestions } from "./RunQuestions";
import { CorrectRunDialog } from "./CorrectRun";
import { QAResults, ReviewFindings } from "./RunResults";
import { RunTerminal } from "./RunTerminal";
import { RunTokens } from "./RunTokens";
import { RunVerification } from "./RunVerification";
import { TargetPosition } from "./TargetPosition";
import { UpdateRunDialog } from "./UpdateRun";
import { olderBaseSentence, useUpdateStatus } from "./updateStatus";
import { usePageTitle, useCloseOnViewChange } from "./pageTitle";
import { isNotFound, runPath } from "./runApi";
import { runEvents } from "./runFeed";
import { runsListHref } from "./runPreferences";
import { askerWord, hasQuestions, stagesAskedQuestions, useRunQuestions } from "./runQuestionsData";
import {
  failedGate,
  flowWord,
  kindWords,
  modeWord,
  nextStep,
  phaseWord,
  type RunKind,
  runPhase,
  type RunPhase,
  runTitle,
  shortSha,
} from "./runWords";

type Detail = components["schemas"]["RunDetail"];

export type RunTab =
  | "progress" | "agents" | "questions" | "design" | "verification" | "changes" | "results" | "findings"
  | "tokens" | "environment" | "qa" | "feedback" | "terminal";

const tabLabels: Record<RunTab, string> = {
  progress: "Progress",
  agents: "Agents",
  questions: "Questions",
  design: "Design & approval",
  verification: "Verification",
  changes: "Changed files",
  results: "Results",
  findings: "Findings",
  tokens: "Tokens & time",
  environment: "Local build",
  qa: "QA",
  feedback: "Draft & feedback",
  terminal: "Terminal",
};

/**
 * One run's detail, read again when the change stream reports a run or unit
 * change (and slowly polled as a safety net; every 15 s while the stream is
 * down). Stale data stays on screen when a read fails. A run that does not
 * exist will not appear by asking again: once a read says so, it is not read
 * until the operator retries.
 */
function useRunDetail(id: string) {
  const [gone, setGone] = useState(false);
  const read = useResource<Detail>(gone ? "" : runPath(id) + "?progressOnly=true", { failure: "Could not read this run.", events: runEvents });
  const missing = isNotFound(read.error) && !read.data;
  useEffect(() => { if (missing) setGone(true); }, [missing]);
  const { refresh: reread } = read;
  const refresh = useCallback(() => { setGone(false); reread(); }, [reread]);
  const failure = read.error ? problem(read.error, "Could not read this run.") : undefined;
  return {
    detail: read.data,
    error: gone ? "No such run." : failure?.message ?? "",
    errorDetail: failure?.detail,
    notFound: gone || missing,
    lastRead: read.lastRead,
    refresh,
  };
}

function tabsFor(detail: Detail, questionsAsked: boolean, waitingQuestions: number): TabItem<RunTab>[] {
  const kind = (detail.run.kind ?? "legacy") as RunKind;
  const feature = kind === "feature";
  const draft = feature && Boolean(detail.proposalUrl);
  const pendingGates = (detail.gates ?? []).filter(gate => gate.controlId).length;
  const findings = detail.review?.findings?.length ?? 0;
  const ids: (RunTab | false)[] = [
    "progress",
    kind !== "legacy" && "agents",
    feature && questionsAsked && "questions",
    feature && detail.flow !== "direct" && "design",
    (feature || kind === "qa") && "verification",
    (feature || kind === "qa") && "changes",
    kind === "qa" && "results",
    kind === "review" && "findings",
    kind !== "legacy" && "tokens",
    feature && "environment",
    draft && "qa",
    draft && "feedback",
    feature && isLocalOrigin(window.location.hostname) && "terminal",
  ];
  return ids.filter((tab): tab is RunTab => Boolean(tab)).map(tab => ({
    id: tab,
    label: tabLabels[tab],
    ...(tab === "agents" && detail.runningAgents ? { count: detail.runningAgents } : {}),
    ...(tab === "questions" && waitingQuestions > 0 ? { count: waitingQuestions } : {}),
    ...(tab === "verification" && pendingGates > 0 ? { count: pendingGates } : {}),
    ...(tab === "findings" && findings > 0 ? { count: findings } : {}),
  }));
}

/** The tab that explains why a blocked run stopped. */
function blockingTab(kind: RunKind): RunTab {
  return kind === "qa" ? "results" : kind === "review" ? "findings" : "verification";
}

/** A failed gate's own error first: its stderr, else what it printed. */
function gateErrorLines(gate: NonNullable<Detail["gates"]>[number]): string[] {
  const text = (gate.stderr || gate.stdout || "").trimEnd();
  if (!text) return [];
  return [...text.split("\n"), ...(gate.truncated ? ["[output truncated]"] : [])];
}

type Dialogs =
  | "answer"
  | "correct"
  | "rework"
  | "rework-checks"
  | "abort"
  | "resume"
  | "update"
  | "start-qa"
  | "qa-rework"
  | undefined;

/** One run: header with state and actions, the Next strip, and its tabs. */
export function RunDetail({ id, view }: { id: string; view: string }) {
  const toast = useToast();
  const { detail, error, errorDetail, notFound, lastRead, refresh } = useRunDetail(id);
  const kind = (detail?.run.kind ?? undefined) as RunKind | undefined;
  const feature = kind === "feature";
  // A step that fails leaves the phase, and changes whether the run takes a correction.
  const questions = useRunQuestions(feature ? id : "", `${detail?.phase} ${detail?.nextAction?.failure?.failedAt ?? ""}`);
  const [dialog, setDialog] = useState<Dialogs>();
  // The offer as confirmed: a poll that changes it does not change an open dialog.
  const [resumeOffer, setResumeOffer] = useState<NonNullable<ReturnType<typeof nextStep>["resume"]>>();
  // Back, Forward or another tab moves to another view: a dialog opened over this one closes with it.
  useCloseOnViewChange(view, () => setDialog(undefined));
  const missing = notFound && !detail;
  usePageTitle(missing ? "Run not found" : undefined);
  const base = "#/runs/" + encodeURIComponent(id);
  const tabHref = (tab: RunTab) => tab === "progress" ? base : `${base}/${tab}`;
  const listHref = runsListHref();

  // The tabs show with the detail; until the questions are read, its stages say whether there are any.
  const known = Boolean(detail) && (!feature || questions.settled);
  const waitingQuestions = questions.data?.state === "waiting" ? questions.data.questions.length : 0;
  const asked = questions.settled ? hasQuestions(questions.data) : stagesAskedQuestions(detail?.stages);
  const tabs: TabItem<RunTab>[] = detail
    ? tabsFor(detail, asked, waitingQuestions)
    : [{ id: "progress", label: tabLabels.progress }];
  const requested = (view || "progress") as RunTab;
  const current: RunTab = tabs.some(tab => tab.id === requested) ? requested : known ? "progress" : requested;

  const title = detail ? runTitle(detail.run) : id;
  const phase: RunPhase | undefined = detail ? runPhase(detail.run, detail) : undefined;
  // The draft's CI results are the forge's, read beside the run: a harvested run whose checks fail is not done.
  const published = phase === "harvested" && Boolean(detail?.proposalUrl) ? detail?.publishedHead || undefined : undefined;
  const checks = useRunChecks(id, published);
  const failing = failingChecks(checks.data);
  const state = phase ? harvestWord(phase, checks.data?.checksState) : undefined;
  const step = detail ? nextStep(detail.run, detail, askerWord(questions.data)) : undefined;
  const next = step && published ? harvestStep(step, checks.data) : step;
  // A Code Review is over with its workflow; its bead stays open until the automation's next sweep.
  const ended = phase === "aborted" || (kind === "review" && phase !== undefined && Boolean(phaseWord(phase).finished));
  const open = detail ? detail.run.status !== "closed" && !ended : false;
  const branch = useUpdateStatus(id, feature && Boolean(detail) && !open);
  const qaFailed = kind === "qa" && Boolean(detail?.qa?.criteria?.some(c => c.result === "fail"));

  function copyId() {
    const done = () => toast.show("ok", `Copied run id ${id}.`);
    const failed = () => toast.show("bad", `Could not copy the run id. It is ${id}.`);
    if (!navigator.clipboard) { failed(); return; }
    navigator.clipboard.writeText(id).then(done, failed);
  }

  // At most one primary, chosen by state; on the tab it points to, the tab's own panel holds the action.
  const primary: ReactNode = (() => {
    if (!detail || !phase) return null;
    if (phase === "awaiting_answers") return <Button tone="primary" onClick={() => setDialog("answer")}>Answer questions</Button>;
    if (phase === "awaiting_approval" && current !== "design") return <Button tone="primary" href={tabHref("design")}>Review design</Button>;
    if (phase === "gate_decision" && current !== "verification") return <Button tone="primary" href={tabHref("verification")}>Resolve gate</Button>;
    if (phase === "blocked" && kind && current !== blockingTab(kind)) return <Button tone="primary" href={tabHref(blockingTab(kind))}>Inspect</Button>;
    if (feature && detail.proposalUrl && !open) return <Button tone="primary" href={detail.proposalUrl} external>Open draft</Button>;
    if (qaFailed && detail.qa && !open) return <Button tone="primary" onClick={() => setDialog("qa-rework")}>Send failures to rework…</Button>;
    if (kind === "review" && !open && (detail.review?.changeUrl || detail.run.sourceUrl)) {
      return <Button tone="primary" href={detail.review?.changeUrl || detail.run.sourceUrl || ""} external>Open change</Button>;
    }
    return null;
  })();
  const secondary: ReactNode[] = [];
  if (detail && feature && open && questions.data?.can_correct && current !== "questions") {
    secondary.push(<Button key="correct" onClick={() => setDialog("correct")}>Correct…</Button>);
  }
  // Rework reopens only a finished feature with a published change; an open run refuses it.
  if (detail && feature && detail.proposalUrl && !open) {
    secondary.push(<Button key="rework" onClick={() => setDialog("rework")}>Rework…</Button>);
  }
  if (branch.data?.update.available) {
    secondary.push(<Button key="update" onClick={() => setDialog("update")}>Update from {branch.data.target}…</Button>);
  }
  if (detail && feature && detail.proposalUrl && !open) {
    secondary.unshift(<Button key="qa" onClick={() => setDialog("start-qa")}>Start AI Manual QA…</Button>);
  }
  if (detail && kind === "qa" && detail.qa?.sourceRunId) {
    secondary.push(<Button key="source" href={"#/runs/" + encodeURIComponent(detail.qa.sourceRunId)}>Open source feature</Button>);
  }
  const menu: MenuItem[] = [
    { id: "copy", label: "Copy run id", icon: "copy", onSelect: copyId },
    ...(feature && isLocalOrigin(window.location.hostname) && known ? [{ id: "terminal", label: "Open terminal tab", onSelect: () => { window.location.hash = tabHref("terminal").slice(1); } }] : []),
    ...(open ? [{ id: "abort", label: "Abort run…", tone: "danger" as const, onSelect: () => setDialog("abort") }] : []),
  ];

  const meta = detail ? [
    <span key="kind">{kindWords[kind ?? "legacy"]}</span>,
    ...(feature && detail.flow ? [<span key="flow">{flowWord(detail.flow)}</span>] : []),
    ...(feature && detail.flow !== "direct" && detail.mode ? [<span key="mode">{modeWord(detail.mode)}</span>] : []),
    <Mono key="id">{id}</Mono>,
    ...(detail.run.source ? [<span key="source">{detail.run.source}</span>] : []),
    ...(detail.run.target ? [<span key="target">target {detail.run.target}{detail.baseCommit ? <> @ <Mono>{shortSha(detail.baseCommit)}</Mono></> : null}</span>] : []),
  ].flatMap((item, index) => index === 0 ? [item] : [<span key={`dot-${index}`} aria-hidden="true">·</span>, item]) : undefined;

  // The Next line: what is happening or what failed, who acts, at most one action.
  // The time shows only where it helps: how long a person has been waited on, or when a step failed.
  const stripAction: ReactNode = (() => {
    if (!detail || !phase) return null;
    if (phase === "awaiting_answers") return <Button size="sm" onClick={() => setDialog("answer")}>Answer questions</Button>;
    if (phase === "awaiting_approval" && current !== "design") return <Button size="sm" href={tabHref("design")}>Review design</Button>;
    if (phase === "gate_decision" && current !== "verification") return <Button size="sm" href={tabHref("verification")}>Resolve gate</Button>;
    if (failing.length > 0 && current !== "verification") return <Button size="sm" href={tabHref("verification")}>Show checks</Button>;
    // Resume continues a failed step, or finishes starting a run dispatch recorded; otherwise a failed run is aborted.
    const offer = next?.resume;
    if (offer && open) return <Button size="sm" onClick={() => { setResumeOffer(offer); setDialog("resume"); }}>Resume…</Button>;
    // A blocked feature continues by its pending gate when one waits; otherwise only abort ends it.
    if (phase === "blocked" && feature && open && next?.gate) {
      return current !== "verification" ? <Button size="sm" href={tabHref("verification")}>Resolve gate</Button> : null;
    }
    if ((phase === "step_failed" || (phase === "blocked" && feature)) && open) return <Button size="sm" onClick={() => setDialog("abort")}>Abort run…</Button>;
    return null;
  })();
  const failedAttempt = next?.failure ? failedGate(detail) : undefined;
  const failureOutput = failedAttempt ? gateErrorLines(failedAttempt) : [];
  const strip = detail && next ? <Banner density="compact" tone={next.tone} title={next.title}
    meta={<>Advances: {next.advancedBy}
      {next.since ? <> · {next.failure ? "failed" : "recorded"} <Timestamp value={next.since} /></> : null}</>}
    action={stripAction ?? undefined}
    detailLabel={failedAttempt ? `Gate error, attempt ${failedAttempt.attempt}` : undefined}
    detail={failedAttempt && failureOutput.length > 0 ? <Stack gap={2}>
      <LogView label={`Gate output, attempt ${failedAttempt.attempt}`} wrap maxLines={12} lines={failureOutput} />
      <GateActions run={id} gate={failedAttempt} onChange={refresh} />
    </Stack> : undefined}>
    {next.sentence}{published ? olderBaseSentence(branch.data) : ""}
  </Banner> : null;

  const panelId = (tab: RunTab) => `run-${id}-${tab}-panel`;
  const done = () => { refresh(); questions.reload(); };
  let content: ReactNode = null;
  if (!detail) content = error ? null : <Loader label="Reading run" />;
  else if (!known && (current === "questions" || !tabs.some(tab => tab.id === current))) content = <Loader label="Reading run" />;
  else if (current === "progress") content = <RunProgress detail={detail} branch={branch.data} tokensHref={kind !== "legacy" ? tabHref("tokens") : undefined} />;
  else if (current === "agents") content = <RunAgents key={id} run={id} />;
  else if (current === "questions") content = <RunQuestions run={id} questions={questions.data} onAnswered={result => { questions.setData(result); refresh(); }} />;
  else if (current === "design") content = <RunDesign key={id} run={id} title={title} onChanged={refresh} />;
  else if (current === "verification") content = <Stack>
    {published && <PublishedChecks checks={checks.data} error={checks.error} refreshing={checks.refreshing}
      onRefresh={checks.refresh} onRework={() => setDialog("rework-checks")} />}
    {published && <TargetPosition status={branch.data} error={branch.error} refreshing={branch.refreshing}
      onRefresh={branch.refresh} onUpdate={() => setDialog("update")} />}
    <RunVerification key={id} run={id} detail={detail} onChange={refresh} />
  </Stack>;
  else if (current === "changes") content = <RunChanges key={id} run={id} />;
  else if (current === "results") content = <QAResults detail={detail} />;
  else if (current === "findings") content = <ReviewFindings key={id} detail={detail} />;
  else if (current === "tokens") content = <RunTokens run={id} detail={detail} pageProblem={Boolean(error)} />;
  else if (current === "environment") content = <RunEnvironment key={id} run={id} title={title} finished={!open}
    offer={branch.data?.localBuild} offerError={branch.error} />;
  else if (current === "qa") content = <ManualQA key={id} run={id} title={title} onRework={refresh} />;
  else if (current === "feedback") content = <ReviewFeedback key={id} run={id} title={title}
    full={detail.flow !== "direct"} criteria={detail.verification?.criteria} onStarted={refresh} />;
  else if (current === "terminal") content = <RunTerminal key={id} id={id} />;

  // A run that does not exist: not a connection problem, so no Freshness and no Retry.
  if (missing) return <Stack gap={5}>
    <PageHeader title="Run not found" />
    <EmptyState title="No such run" action={<Button href={listHref}>Back to Runs</Button>}>
      No run has the id <Mono>{id}</Mono>. It may have been removed, or the address may be mistyped.
    </EmptyState>
  </Stack>;

  return <Stack gap={5}>
    <PageHeader title={title} titleFace="text"
      back={{ label: "Runs", href: listHref }}
      // While the run is read its id is the title, once; the trail and meta line follow with the run.
      breadcrumb={detail ? [{ label: "Runs", href: listHref }, ...(kind ? [{ label: kindWords[kind] }] : []), { label: title }] : undefined}
      status={state ? <Pill tone={state.tone}>{state.word}</Pill> : undefined}
      meta={meta}
      freshness={detail || error ? <Freshness state={error ? (detail ? "stale" : "offline") : "live"} at={lastRead}
        reason={error ? "the run could not be read" : undefined} onRefresh={refresh} /> : undefined}
      actions={detail ? <>{primary}{secondary}<Menu label={`More actions for ${title}`} items={menu} tone="secondary" /></> : undefined} />
    {error && <Banner tone="bad" detail={errorDetail} action={<Button size="sm" onClick={refresh}>Retry</Button>}>
      {detail ? "Showing the run as last read. " : ""}{error}
    </Banner>}
    {strip}
    {(detail || !error) && <Stack gap={3}>
      <Tabs label="Run views" variant="secondary" overflow="scroll" value={current} items={tabs} panelId={panelId}
        onChange={tab => { window.location.hash = tabHref(tab).slice(1); }} />
      <TabPanel id={panelId(current)}>{content}</TabPanel>
    </Stack>}
    {!detail && error && <Text variant="muted">Retry, or go back to the runs list.</Text>}
    {dialog === "answer" && <AnswerQuestionsDialog run={id} questions={questions.data} onClose={() => setDialog(undefined)}
      onAnswered={result => { questions.setData(result); refresh(); }} />}
    {dialog === "correct" && questions.data && <CorrectRunDialog run={id} questions={questions.data} onClose={() => setDialog(undefined)}
      onCorrected={result => { questions.setData(result); refresh(); }} />}
    {(dialog === "rework" || dialog === "rework-checks") && detail && <ReworkDialog run={id} title={title} full={detail.flow !== "direct"} criteria={detail.verification?.criteria}
      failing={failing.map(check => check.name)} withChecks={dialog === "rework-checks"} onClose={() => setDialog(undefined)} onStarted={done} />}
    {dialog === "abort" && <AbortRunDialog id={id} title={title} onClose={() => setDialog(undefined)} onAborted={done} />}
    {dialog === "resume" && resumeOffer && <ResumeRunDialog id={id} title={title} resume={resumeOffer}
      onClose={() => setDialog(undefined)} onResumed={done} />}
    {dialog === "update" && branch.data && <UpdateRunDialog id={id} title={title} direct={detail?.flow === "direct"} status={branch.data}
      onClose={() => setDialog(undefined)} onUpdated={done} />}
    {dialog === "start-qa" && <StartManualQADialog run={id} title={title} onClose={() => setDialog(undefined)} onStarted={done} />}
    {dialog === "qa-rework" && detail?.qa && <QAReworkDialog report={detail.qa} title={detail.qa.sourceRunId} onClose={() => setDialog(undefined)} onDone={done} />}
  </Stack>;
}
