import { render, screen } from "@testing-library/react";
import { expect, it } from "vitest";
import { ReviewFindings } from "./RunResults";

const review = { orderName: "", forge: "github" as const, repository: "example/widgets", changeNumber: 7, headSha: "", lanes: [], findings: [] };
const run = { id: "demo-sdo", kind: "review", title: "example/widgets #7", owned: false, progress: { closed: 0, total: 1 } } as const;

it("does not report a clean revision while the reviewers are still working", () => {
  const { rerender } = render(<ReviewFindings detail={{ run: { ...run, status: "open" }, units: [], review }} />);
  expect(screen.getByText(/The reviewers are still working/)).toBeVisible();
  expect(screen.queryByText("No verified findings on this revision.")).toBeNull();
  rerender(<ReviewFindings detail={{ run: { ...run, status: "closed" }, units: [], review: { ...review, verdict: "pass" } }} />);
  expect(screen.getByText("No verified findings on this revision.")).toBeVisible();
});

it("shows a finding's impact with its evidence and fix", () => {
  const finding = { path: "store.go", line: 3, side: "old" as const, severity: "medium", confidence: "high", claim: "The guard is gone.",
    impact: "A row repeats.", evidence: "Line 3 was removed.", suggestedFix: "Restore it." };
  render(<ReviewFindings detail={{ run: { ...run, status: "closed" }, units: [], review: { ...review, verdict: "changes_requested", findings: [finding] } }} />);
  expect(screen.getByText(/Impact: A row repeats\./)).toBeVisible();
});

it("says which findings are new, still open or fixed after an earlier review", () => {
  const finding = (claim: string, line: number) => ({ path: "store.go", line, side: "new" as const, severity: "medium", confidence: "high", claim, evidence: "It is reachable.", suggestedFix: "Restore it." });
  const { rerender } = render(<ReviewFindings detail={{ run: { ...run, status: "closed" }, units: [], review: { ...review, verdict: "changes_requested",
    findings: [{ ...finding("The guard is gone.", 3), followUp: "open" }, { ...finding("The total is wrong.", 8), followUp: "new" }, { ...finding("The name is unclear.", 9), followUp: "resolved" }],
    fixedFindings: [finding("The limit is ignored.", 5)] } }} />);
  for (const word of ["Still open", "New", "Resolved by a person", "Fixed"]) expect(screen.getByText(word)).toBeVisible();
  rerender(<ReviewFindings detail={{ run: { ...run, status: "closed" }, units: [], review: { ...review, verdict: "changes_requested", findings: [finding("The guard is gone.", 3)] } }} />);
  expect(screen.queryByText("State")).toBeNull();
});

it("says what a review after an earlier one covers", () => {
  const detail = { run: { ...run, status: "closed" }, units: [] } as const;
  const { rerender } = render(<ReviewFindings detail={{ ...detail, units: [], review: { ...review, verdict: "pass", coverage: "changes", previousRunId: "demo-one", previousHeadSha: "0123456789abcdef" } }} />);
  expect(screen.getByText("The changes since 0123456789ab, reviewed by run demo-one")).toBeVisible();
  rerender(<ReviewFindings detail={{ ...detail, units: [], review: { ...review, verdict: "pass", coverage: "full", coverageReason: "the branch was rebased and its diff changed" } }} />);
  expect(screen.getByText("The whole change: the branch was rebased and its diff changed")).toBeVisible();
});

it("says why a failed review has no findings, before any sweep closes its bead", () => {
  const nextAction = { state: "blocked", currentStep: "Code Review Fail", waitingFor: "Nothing; the review failed.", advanceBy: "Operator" } as const;
  render(<ReviewFindings detail={{ run: { ...run, status: "in_progress", nextAction }, units: [], nextAction, review: { ...review, failureReason: "Triage is blocked: no confirmed profile" } }} />);
  expect(screen.getByText("Triage is blocked: no confirmed profile")).toBeVisible();
  expect(screen.getByText(/ended without a result/)).toBeVisible();
  expect(screen.queryByText(/still working/)).toBeNull();
});

it("leads to the rework of the run that published the reviewed revision, and says when it moved on", () => {
  const finding = { path: "store.go", line: 3, side: "new" as const, severity: "high", confidence: "high", claim: "The guard is gone.", evidence: "Read it.", suggestedFix: "Restore it." };
  const detail = (featurePublishedHead: string) => ({ run: { ...run, status: "closed" }, units: [],
    review: { ...review, headSha: "abc", verdict: "changes_requested", posted: false, findings: [finding], featureRunId: "demo-1", featurePublishedHead } });
  const { rerender } = render(<ReviewFindings detail={detail("abc")} />);
  expect(screen.getByRole("link", { name: "Choose findings for rework…" })).toHaveAttribute("href", "#/runs/demo-1/feedback");
  rerender(<ReviewFindings detail={detail("def")} />);
  expect(screen.queryByRole("link", { name: "Choose findings for rework…" })).toBeNull();
  expect(screen.getByText(/Run demo-1 has published another revision since this review/)).toBeVisible();
});
