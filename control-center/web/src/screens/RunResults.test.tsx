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
