import { useEffect, useState } from "react";
import { apiError, problem, requestJSON, type Problem } from "../api/client";
import { useResource } from "../api/resource";
import type { components } from "../api/schema";
import {
  Banner,
  Button,
  Checkbox,
  Dialog,
  EmptyState,
  Field,
  Grid,
  KeyValue,
  Loader,
  RunTypeCard,
  SegmentedControl,
  Select,
  Stack,
  Text,
  TextField,
  type RunTypeCardKind,
} from "../design-system";
import { postsFindingsWords, reviewAgainWords, wholeChangeLabel } from "./automationWords";
import { profilePath } from "./ProjectProfile";
import { readDefaultRunMode } from "./runPreferences";

type Run = components["schemas"]["Run"];
type ReviewOrder = components["schemas"]["ReviewOrder"];
type ReviewResult = components["schemas"]["ReviewDispatchResult"];
type ExistingReview = components["schemas"]["ReviewExistingRun"] & { reason: string };
type Stage = "type" | "details" | "confirm";
type Profile = components["schemas"]["ProjectProfile"];

/** A change to review: a positive number (#12 or 12) or the change's full http(s) URL. */
function validChange(value: string): boolean {
  const text = value.trim();
  return /^#?[1-9][0-9]*$/.test(text) || changeUrl(text);
}

/** A pasted pull or merge request URL, which names its repository: it needs no automation chosen. */
function changeUrl(value: string): boolean {
  return /^https?:\/\/\S+$/i.test(value.trim());
}

const changeUrlShape = "Paste a GitHub pull request URL (…/pull/12) or a GitLab merge request URL (…/-/merge_requests/12).";

/**
 * A pasted change URL as `bulletfarm review URL` reads it: the forge host and
 * repository of a GitHub pull or GitLab merge request, or why it is not one.
 */
function parseChangeUrl(value: string): { host: string; repository: string } | { problem: string } {
  let url: URL;
  try { url = new URL(value.trim()); } catch { return { problem: `This is not a URL. ${changeUrlShape}` }; }
  const match = /^\/([^/]+\/[^/]+)\/pull\/[1-9][0-9]*\/?$/.exec(url.pathname) ?? /^\/(.+)\/-\/merge_requests\/[1-9][0-9]*\/?$/.exec(url.pathname);
  if (!match?.[1]) {
    return { problem: /\/(?:-\/)?issues(?:\/|$)/.test(url.pathname)
      ? `This URL names an issue, not a pull or merge request. ${changeUrlShape}`
      : `This URL is not a pull or merge request. ${changeUrlShape}` };
  }
  return { host: url.host.toLowerCase(), repository: match[1].toLowerCase() };
}

/** The forge host an automation watches: its own, or the forge's public one. */
function orderHost(order: ReviewOrder): string {
  return (order.host || (order.forge === "gitlab" ? "gitlab.com" : "github.com")).toLowerCase();
}

/**
 * The automation that watches a pasted change's repository, as the CLI's
 * `bulletfarm review URL` finds it: the same host and repository path.
 */
function watchingOrder(orders: readonly ReviewOrder[] | undefined, target: { host: string; repository: string }): ReviewOrder | undefined {
  return orders?.find(order => order.repository.toLowerCase() === target.repository && orderHost(order) === target.host);
}

/**
 * Why a review request cannot start, said at the details step rather than
 * after Start: a change number without an automation, a URL that is not a
 * pull or merge request, or a repository no automation watches.
 */
function reviewChangeProblem(change: string, orders: readonly ReviewOrder[] | undefined, selected: ReviewOrder | undefined): string | undefined {
  const text = change.trim();
  if (!text) return undefined;
  if (!validChange(text)) return "Enter a positive change number, such as 12, or the change's full URL.";
  if (!changeUrl(text)) return selected ? undefined : "A change number needs an automation: choose one, or paste the change's full URL.";
  const target = parseChangeUrl(text);
  if ("problem" in target) return target.problem;
  if (selected) {
    return selected.repository.toLowerCase() === target.repository && orderHost(selected) === target.host ? undefined
      : `${selected.name} watches ${selected.repository}, not ${target.repository}. Choose the automation for that repository, or leave the choice to the one watching it.`;
  }
  return watchingOrder(orders, target) ? undefined
    : `No Code Review automation watches ${target.repository} on ${target.host}. Create one in Automations first; a one-off review uses an existing automation's reviewers.`;
}

const unconfirmedProfile = "The rig's project profile is not confirmed, so a feature cannot start yet. Review, verify and approve it in Settings › Project first.";

const runTypes = [
  {
    kind: "feature",
    description: "Plan and implement one specification with the selected flow.",
    result: "A checked draft pull or merge request.",
  },
  {
    kind: "qa",
    description: "Exercise one published feature revision against its acceptance criteria.",
    result: "A hands-on QA plan, observations, and report.",
  },
  {
    kind: "review",
    description: "Review one pull or merge request with the Code Review automation that watches its repository.",
    result: "Verified findings recorded for the selected change.",
  },
] as const;

const typeNames: Record<RunTypeCardKind, string> = {
  feature: "Feature",
  qa: "AI Manual QA",
  review: "Code Review",
};

export function NewRun({ onClose, onStarted }: { onClose: () => void; onStarted: (id: string) => void }) {
  const [stage, setStage] = useState<Stage>("type");
  const [kind, setKind] = useState<RunTypeCardKind>();
  const [spec, setSpec] = useState("");
  const [flow, setFlow] = useState<"full" | "direct">("full");
  const [tester, setTester] = useState(true);
  const [questions, setQuestions] = useState<"ask" | "assume">("ask");
  const [mode, setMode] = useState<"manual" | "automatic">(() => readDefaultRunMode());
  const [features, setFeatures] = useState<Run[]>();
  const [sourceFeature, setSourceFeature] = useState("");
  const [orders, setOrders] = useState<ReviewOrder[]>();
  const [order, setOrder] = useState("");
  const [change, setChange] = useState("");
  // The review a request would duplicate, as the service named it; force
  // starts another one of a finished review after the operator confirms.
  const [existing, setExisting] = useState<ExistingReview>();
  const [force, setForce] = useState(false);
  const [full, setFull] = useState(false);
  const [readError, setReadError] = useState("");
  const [readRevision, setReadRevision] = useState(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();
  const [notice, setNotice] = useState("");
  // A feature cannot start until the rig's project profile is confirmed.
  const [profileBlocked, setProfileBlocked] = useState(false);
  // Read when a feature is chosen, so an unconfirmed profile is said before Start rather than after.
  const profile = useResource<Profile>(kind === "feature" ? profilePath : "", { failure: "Could not read the project profile.", interval: 0 });
  const unconfirmed = kind === "feature" && typeof profile.data?.state === "string" && profile.data.state !== "confirmed" && !profile.data.confirmed;

  useEffect(() => {
    if (stage !== "details" || (kind !== "qa" && kind !== "review")) return;
    const controller = new AbortController();
    setReadError("");
    async function read() {
      const isQa = kind === "qa";
      const url = isQa ? "/api/v1/runs?featuresOnly=true&includeCompleted=true" : "/api/v1/review-orders";
      try {
        const response = await fetch(url, { signal: controller.signal });
        const body = await response.json().catch(() => ({}));
        if (!response.ok) throw new Error(body.message || `Could not read ${isQa ? "completed features" : "Code Review automations"}.`);
        if (controller.signal.aborted) return;
        if (isQa) {
          const list = body as components["schemas"]["RunList"];
          setFeatures(list.runs);
        } else {
          setOrders((body as { orders: ReviewOrder[] }).orders);
        }
      } catch (err) {
        if (!controller.signal.aborted) {
          setReadError(err instanceof Error ? err.message : "Could not read the run choices.");
        }
      }
    }
    void read();
    return () => controller.abort();
  }, [kind, readRevision, stage]);

  const eligibleFeatures = (features ?? []).filter(run => run.status === "closed" && Boolean(run.publishedHead));
  const selectedFeature = eligibleFeatures.find(run => run.id === sourceFeature);
  const selectedOrder = orders?.find(item => item.name === order);
  const reading = stage === "details" && ((kind === "qa" && !features) || (kind === "review" && !orders)) && !readError;
  const pastedUrl = changeUrl(change);
  const changeError = kind === "review" ? reviewChangeProblem(change, orders, selectedOrder) : undefined;
  // A pasted URL names its repository: the automation watching it reviews it, as with `bulletfarm review URL`.
  const pastedTarget = !selectedOrder && pastedUrl ? parseChangeUrl(change) : undefined;
  const matchedOrder = pastedTarget && !("problem" in pastedTarget) ? watchingOrder(orders, pastedTarget) : undefined;
  const reviewer = selectedOrder ?? matchedOrder;
  const canReview = kind === "feature" ? Boolean(spec.trim()) && !unconfirmed
    : kind === "qa" ? Boolean(selectedFeature)
      : kind === "review" ? Boolean(change.trim()) && !changeError : false;

  function reviewDetails() {
    if (!canReview || busy) return;
    setError(undefined);
    setNotice("");
    setExisting(undefined);
    setForce(false);
    setFull(false);
    setStage("confirm");
  }

  // A dispatch or Manual QA start that recorded its run but could not start
  // it names the run: resume it (a QA start is retried and reuses it), or
  // abort it to discard it.
  const leftBehind = kind === "feature" || kind === "qa" ? error?.runId : undefined;
  async function settle(action: "resume" | "abort") {
    if (!leftBehind || busy) return;
    if (action === "resume" && kind === "qa") {
      await start();
      return;
    }
    setBusy(true);
    try {
      if (action === "resume") {
        const result = await requestJSON<components["schemas"]["DesignActionResult"]>(
          `/api/v1/runs/${encodeURIComponent(leftBehind)}/resume`, { method: "POST" }, `Could not resume run ${leftBehind}.`);
        onStarted(result.run_id);
        return;
      }
      await requestJSON(`/api/v1/runs/${encodeURIComponent(leftBehind)}/abort`, { method: "POST" }, `Could not abort run ${leftBehind}.`);
      setError(undefined);
      setNotice(`Run ${leftBehind} was aborted. Nothing else was dispatched.`);
    } catch (err) {
      const failure = problem(err, `Could not ${action} run ${leftBehind}.`);
      setError({ ...failure, runId: leftBehind });
    } finally {
      setBusy(false);
    }
  }

  async function start() {
    if (!kind || busy) return;
    setBusy(true);
    setError(undefined);
    setNotice("");
    setProfileBlocked(false);
    try {
      let url = "/api/v1/runs";
      let payload: Record<string, unknown> = { spec: spec.trim(), mode, flow, questions, ...(flow === "direct" && { tester }) };
      if (kind === "qa") {
        if (!selectedFeature) throw new Error("Choose a published feature revision.");
        url = `/api/v1/runs/${encodeURIComponent(selectedFeature.id)}/qa`;
        payload = {};
      } else if (kind === "review") {
        if (!change.trim() || (!selectedOrder && !pastedUrl)) throw new Error("Paste a pull or merge request URL, or choose an automation and enter a change number.");
        url = "/api/v1/reviews/dispatch";
        payload = { ...(selectedOrder ? { order: selectedOrder.name } : {}), change: change.trim(), dryRun: false, ...(force && { force: true, ...(full && { full: true }) }) };
      }
      const response = await fetch(url, kind === "qa" ? { method: "POST" } : {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload),
      });
      const body = await response.json().catch(() => ({}));
      if (!response.ok) {
        if (kind === "feature" && /rig profile/i.test(`${body.message ?? ""} ${body.detail ?? ""}`)) {
          // The pack's message names its CLI; the panel says where to act here and keeps the pack's words as detail.
          setProfileBlocked(true);
          profile.refresh();
          const detail = [body.message, body.detail].filter(Boolean).join("\n");
          throw apiError(response.status, { ...body, message: "The feature did not start: the rig's project profile is not confirmed, or the rig no longer has the confirmed version. Review, verify and approve it in Settings › Project.", detail }, "Could not start the run.");
        }
        throw apiError(response.status, body, "Could not start the run.");
      }
      let id = "";
      if (kind === "feature") {
        id = (body as components["schemas"]["DesignActionResult"]).run_id;
      } else if (kind === "qa") {
        id = (body as components["schemas"]["ManualQAReport"]).qaRunId;
      } else {
        const result = body as ReviewResult;
        if (result.status !== "started" && result.existing) {
          // Stay on the confirmation: name the run, open it, or review again.
          setForce(false);
          setFull(false);
          setExisting({ ...result.existing, reason: result.reason || `Run ${result.existing.runId} already reviews this change.` });
          return;
        }
        if (result.status !== "started") {
          setStage("details");
          throw new Error(result.reason || "The review was skipped; no run started.");
        }
        // The run is the review bead (runId); workflowId is gc's root, which no run view opens.
        const started = result.changes.find(item => item.runId || item.beadId);
        id = started?.runId || started?.beadId || "";
        if (!id) throw new Error("The review started without returning its run id.");
      }
      if (!id) throw new Error("The service did not return the new run id.");
      onStarted(id);
    } catch (err) {
      setError(problem(err, "Could not start the run."));
    } finally {
      setBusy(false);
    }
  }

  const startLabel = kind === "feature" ? "Start feature" : kind === "qa" ? "Start QA" : "Start review";
  const actions = stage === "type" ? (
    <Button tone="primary" disabled={!kind} onClick={() => { setError(undefined); setStage("details"); }}>Continue</Button>
  ) : stage === "details" ? (
    <>
      <Button disabled={busy} onClick={() => { setError(undefined); setStage("type"); }}>Back</Button>
      <Button tone="primary" disabled={!canReview || busy || reading} onClick={reviewDetails}>Review run</Button>
    </>
  ) : leftBehind ? (
    <>
      <Button tone="danger" disabled={busy} onClick={() => void settle("abort")}>Abort run</Button>
      <Button tone="primary" loading={busy} onClick={() => void settle("resume")}>{kind === "qa" ? "Retry QA" : "Resume run"}</Button>
    </>
  ) : (
    <>
      <Button disabled={busy} onClick={() => { setError(undefined); setNotice(""); setExisting(undefined); setForce(false); setFull(false); setStage("details"); }}>Back</Button>
      {existing && !force
        ? !existing.active && <Button tone="primary" onClick={() => setForce(true)}>Review again…</Button>
        : <Button tone="primary" loading={busy} onClick={() => void start()}>{force ? "Start another review" : startLabel}</Button>}
    </>
  );

  return (
    <Dialog open onClose={onClose} dismissible={!busy} title="New run" actions={actions}>
      <Stack gap={4}>
        {(error || (readError && stage === "details")) && (
          <Banner tone="bad" focusOnChange detail={error?.detail} action={error && profileBlocked ? <Button size="sm" href="#/settings/project" onClick={onClose}>Review project profile</Button> : readError && !error ? <Button size="sm" onClick={() => setReadRevision(value => value + 1)}>Retry</Button> : undefined}>
            {error?.message || readError}
          </Banner>
        )}
        {notice && <Banner tone="idle" focusOnChange>{notice}</Banner>}
        {existing && stage === "confirm" && !error && (
          <Banner tone="wait" focusOnChange title={existing.active ? "Being reviewed" : "Already reviewed"}
            action={<Button size="sm" href={"#/runs/" + encodeURIComponent(existing.runId)} onClick={onClose}>Open run {existing.runId}</Button>}>
            {existing.reason}
          </Banner>
        )}
        {unconfirmed && stage !== "type" && !profileBlocked && (
          <Banner tone="wait" action={<Button size="sm" href="#/settings/project" onClick={onClose}>Review project profile</Button>}>{unconfirmedProfile}</Banner>
        )}
        {stage === "type" && (
          <>
            <Text>Choose the work to start. You can review every setting before anything is dispatched.</Text>
            <Grid min="sm">
              {runTypes.map(item => (
                <RunTypeCard key={item.kind} {...item} selected={kind === item.kind} onSelect={() => setKind(item.kind)} />
              ))}
            </Grid>
          </>
        )}
        {stage === "details" && kind === "feature" && (
          <>
            <TextField label="Specification" value={spec} onChange={setSpec} disabled={busy} placeholder="specs/export or https://…" required />
            <Field label="Flow" kind="group" hint={flow === "full"
              ? "The Architect assigns specialists and selects testing for each part of the design."
              : "Solo implements the spec directly."}>
              <SegmentedControl label="Flow" value={flow} disabled={busy} onChange={setFlow}
                options={[{ value: "full", label: "Full" }, { value: "direct", label: "Direct" }]} />
            </Field>
            {flow === "full" && (
              <Field label="Design approval" kind="group">
                <SegmentedControl label="Design approval" value={mode} disabled={busy} onChange={setMode}
                  options={[{ value: "manual", label: "Manual" }, { value: "automatic", label: "Automatic" }]} />
              </Field>
            )}
            {flow === "direct" && <Checkbox label="Run Tester" checked={tester} onChange={setTester} disabled={busy} />}
            <Field label="Clarifying questions" kind="group" hint={questions === "ask"
              ? `Before ${flow === "full" ? "the design" : "the code"}, the ${flow === "full" ? "Architect" : "Solo developer"} may ask up to five questions that change the result. With none, the run continues at once.`
              : "Skip questions: the agent records its own assumptions and starts at once."}>
              <SegmentedControl label="Clarifying questions" value={questions} disabled={busy} onChange={setQuestions}
                options={[{ value: "ask", label: "Ask first" }, { value: "assume", label: "Skip" }]} />
            </Field>
          </>
        )}
        {stage === "details" && kind === "qa" && (
          <>
            {reading && <Loader label="Reading completed features" />}
            {!reading && !readError && eligibleFeatures.length === 0 && (
              <EmptyState title="No published features">A closed feature with a recorded published revision is required before QA can start.</EmptyState>
            )}
            {eligibleFeatures.length > 0 && (
              <>
                <Select label="Completed feature" placeholder="Choose a feature" value={sourceFeature} disabled={busy}
                  onChange={setSourceFeature} options={eligibleFeatures.map(run => ({ value: run.id, label: `${run.title || run.id} (${run.id})` }))} required />
                {selectedFeature && <KeyValue items={[{ label: "Published revision", value: selectedFeature.publishedHead, data: true }]} />}
              </>
            )}
          </>
        )}
        {stage === "details" && kind === "review" && (
          <>
            {reading && <Loader label="Reading Code Review automations" />}
            {!reading && !readError && orders?.length === 0 && (
              <EmptyState title="No automations" action={<Button onClick={() => {
                onClose();
                window.location.hash = "/automations/new/code-review";
              }}>New Code Review automation</Button>}>Create a Code Review automation for the repository first; this one-off run uses its reviewers without changing it.</EmptyState>
            )}
            {!!orders?.length && (
              <>
                <TextField label="Pull or merge request" hint="Paste the change's full URL, or enter its number and choose the automation below."
                  error={changeError} value={change} onChange={setChange} disabled={busy} required />
                <Select label="Automation" value={order} disabled={busy} onChange={setOrder}
                  hint={pastedUrl && !order ? (matchedOrder ? `${matchedOrder.name} watches this repository and reviews it.` : "The automation that watches the change's repository reviews it.") : undefined}
                  options={[{ value: "", label: "Watching the change's repository" }, ...orders.map(item => ({ value: item.name, label: `${item.name} — ${item.repository}` }))]} />
              </>
            )}
          </>
        )}
        {stage === "confirm" && kind && (
          <>
            <Text>{leftBehind
              ? kind === "qa"
                ? `Manual QA run ${leftBehind} was recorded but did not start. Retry to start it again, or abort it to discard it.`
                : `Run ${leftBehind} was recorded with these settings but did not start. Resume it to finish starting it, or abort it to discard it.`
              : existing && force
                ? `Run ${existing.runId} already reviewed ${existing.sameHead ? "this revision" : "an earlier revision of this change"}. ${reviewAgainWords(existing.sameHead)} Confirm to start it.`
                : existing
                  ? existing.active
                    ? "Nothing was dispatched. Open the active review, or abort it before starting another."
                    : "Nothing was dispatched. Open the earlier review, or review the change again."
                  : "Confirm these settings to start the run. Nothing has been dispatched yet."}</Text>
            {existing && force && !existing.sameHead && <Checkbox label={wholeChangeLabel} checked={full} disabled={busy} onChange={setFull} />}
            <KeyValue items={kind === "feature" ? [
              { label: "Run type", value: typeNames[kind] },
              { label: "Specification", value: spec.trim(), data: true },
              { label: "Flow", value: flow === "full" ? "Full" : "Direct" },
              ...(flow === "full" ? [{ label: "Design approval", value: mode === "manual" ? "Manual" : "Automatic" }]
                : [{ label: "Tester", value: tester ? "Enabled" : "Disabled" }]),
              { label: "Clarifying questions", value: questions === "ask" ? "Ask first (up to five)" : "Skip" },
            ] : kind === "qa" ? [
              { label: "Run type", value: typeNames[kind] },
              { label: "Source feature", value: `${selectedFeature?.title || sourceFeature} (${sourceFeature})` },
              { label: "Published revision", value: selectedFeature?.publishedHead, data: true },
            ] : [
              { label: "Run type", value: typeNames[kind] },
              { label: "Automation", value: selectedOrder ? `${selectedOrder.name} — ${selectedOrder.repository}`
                : matchedOrder ? `${matchedOrder.name} — ${matchedOrder.repository} (watches this repository)` : "The one that watches this repository" },
              { label: "Pull or merge request", value: change.trim(), data: true },
              ...(reviewer ? [{ label: "Findings", value: postsFindingsWords(reviewer.mode === "post") }] : []),
              ...(existing && force ? [{ label: "Review again", value: `Yes, after run ${existing.runId}` }] : []),
            ]} />
          </>
        )}
      </Stack>
    </Dialog>
  );
}
