import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { AnswerQuestionsDialog, RunQuestions } from "./RunQuestions";

afterEach(() => vi.unstubAllGlobals());

const waiting = {
  run_id: "demo-1", phase: "awaiting_answers", flow: "full", mode: "ask", state: "waiting", role: "architect",
  summary: "The spec asks for a CSV export.", path: "specs/export/questions.md",
  questions: [
    { id: "q1", question: "Which separator?", why: "It changes the file format.", default: "Comma" },
    { id: "q2", question: "Include archived records?", why: "It changes the query.", default: "No" },
  ],
};

it("answers in a modal: every question or the proposed defaults, and says so in a toast", async () => {
  const user = userEvent.setup();
  const answered = { ...waiting, state: "answered", phase: "planning", answered_at: "2026-12-08T10:00:00Z", answered_by: "operator",
    questions: waiting.questions.map((q, i) => ({ ...q, answer: i ? "No" : "Semicolon", answer_source: i ? "default" : "operator" })) };
  const fetch = vi.fn(async (_url: string, init?: RequestInit) => Response.json(init?.method === "POST" ? answered : waiting));
  vi.stubGlobal("fetch", fetch);
  const onAnswered = vi.fn();
  renderWithToasts(<RunQuestions run="demo-1" onAnswered={onAnswered} />);
  expect(await screen.findByText("Waiting for answers")).toBeVisible();
  expect(screen.getByText("Which separator?")).toBeVisible();
  expect(screen.getByText("Question 1")).toBeVisible();

  await user.click(screen.getByRole("button", { name: "Answer questions" }));
  const submit = screen.getByRole("button", { name: "Submit answers" });
  expect(submit).toBeDisabled();
  await user.type(screen.getByRole("textbox", { name: /Question 1\. Which separator/ }), "Semicolon");
  expect(submit).toBeDisabled();
  await user.click(screen.getByRole("checkbox", { name: /proposed default for questions I leave empty/ }));
  await user.click(submit);

  const post = fetch.mock.calls.find(call => call[1]?.method === "POST");
  expect(post?.[0]).toBe("/api/v1/runs/demo-1/answers");
  expect(JSON.parse(String(post?.[1]?.body))).toEqual({ answers: { q1: "Semicolon" }, defaults: true });
  expect(onAnswered).toHaveBeenCalledOnce();
  expect(await screen.findByText("Answered")).toBeVisible();
  expect(screen.getByText("No (accepted default)")).toBeVisible();
  expect(screen.getByText("Answers sent. The Architect continues.")).toBeVisible();
  expect(screen.queryByText("2026-12-08T10:00:00Z")).toBeNull();
});

it("accepts every default in one action", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async (_url: string, init?: RequestInit) => Response.json(init?.method === "POST" ? { ...waiting, state: "answered" } : waiting));
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<RunQuestions run="demo-1" />);
  await user.click(await screen.findByRole("button", { name: "Answer questions" }));
  await user.click(screen.getByRole("button", { name: "Accept all defaults" }));
  const post = fetch.mock.calls.find(call => call[1]?.method === "POST");
  expect(JSON.parse(String(post?.[1]?.body))).toEqual({ answers: {}, defaults: true });
});

it("reads the questions itself when opened from the runs list", async () => {
  const fetch = vi.fn(async () => Response.json(waiting));
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<AnswerQuestionsDialog run="demo-1" onClose={vi.fn()} />);
  expect(await screen.findByRole("textbox", { name: /Question 2\. Include archived records/ })).toBeVisible();
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-1/questions", expect.anything());
});

it("shows nothing for a run without questions", async () => {
  const fetch = vi.fn(async () => Response.json({ ...waiting, state: "none", questions: [] }));
  vi.stubGlobal("fetch", fetch);
  const { container } = render(<RunQuestions run="demo-1" />);
  await vi.waitFor(() => expect(fetch).toHaveBeenCalled());
  await vi.waitFor(() => expect(container).toBeEmptyDOMElement());
});

it("changes the spec with the answers, and sends only the files that changed", async () => {
  const user = userEvent.setup();
  const editable = { ...waiting, spec_files: [{ path: "spec.md", content: "Commas." }, { path: "notes.md", content: "Notes." }, { path: "layout.png" }] };
  const fetch = vi.fn(async (_url: string, init?: RequestInit) => Response.json(init?.method === "POST" ? { ...waiting, state: "answered" } : editable));
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<RunQuestions run="demo-1" />);
  await user.click(await screen.findByRole("button", { name: "Answer questions" }));
  expect(screen.getByText("layout.png")).toBeVisible();
  await user.click(screen.getByText("spec.md"));
  const text = screen.getByRole("textbox", { name: "Text of spec.md" });
  await user.clear(text);
  await user.type(text, "Semicolons.");
  expect(screen.getByText("spec.md (changed)")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Accept all defaults" }));
  const post = fetch.mock.calls.find(call => call[1]?.method === "POST");
  expect(JSON.parse(String(post?.[1]?.body))).toEqual({ answers: {}, defaults: true, spec_files: [{ path: "spec.md", content: "Semicolons." }] });
  expect(await screen.findByText("Answers sent and the spec changed. The Architect continues.")).toBeVisible();
});

const released = { ...waiting, state: "answered", phase: "planning", can_correct: true,
  questions: waiting.questions.map(q => ({ ...q, answer: q.default, answer_source: "default" })) };

it("corrects an answer: says what follows, sends only what changed and keeps the original visible", async () => {
  const user = userEvent.setup();
  const corrected = { ...released, answers_revision: 1,
    questions: [{ ...released.questions[0], answer: "Tab", answer_source: "operator", original_answer: "Comma" }, released.questions[1]],
    corrections: [{ revision: 1, at: "2026-12-08T10:00:00Z", by: "operator", question: "q1", text: "Tab" },
      { revision: 1, at: "2026-12-08T10:00:00Z", by: "operator", text: "Rows are capped." }] };
  const fetch = vi.fn(async (_url: string, init?: RequestInit) => Response.json(init?.method === "POST" ? corrected : released));
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<RunQuestions run="demo-1" />);
  await user.click(await screen.findByRole("button", { name: "Correct…" }));
  expect(screen.getByText(/not accepted until it follows the correction/)).toBeVisible();
  const submit = screen.getByRole("button", { name: "Record correction" });
  expect(submit).toBeDisabled();
  const answer = screen.getByRole("textbox", { name: /Question 1\. Which separator/ });
  expect(answer).toHaveValue("Comma");
  await user.clear(answer);
  await user.type(answer, "Tab");
  await user.type(screen.getByRole("textbox", { name: /Something else to follow/ }), "Rows are capped.");
  await user.click(submit);
  const post = fetch.mock.calls.find(call => call[1]?.method === "POST");
  expect(post?.[0]).toBe("/api/v1/runs/demo-1/corrections");
  expect(JSON.parse(String(post?.[1]?.body))).toEqual({ answers: { q1: "Tab" }, note: "Rows are capped." });
  expect(await screen.findByText("Corrected answer")).toBeVisible();
  expect(screen.getByText("Answered before")).toBeVisible();
  expect(screen.getByText("Rows are capped.")).toBeVisible();
});

it("keeps the correction dialog open with the reason when the run no longer takes it", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async (_url: string, init?: RequestInit) => init?.method === "POST"
    ? Response.json({ error: "correction_rejected", message: "Use rework once the draft is published." }, { status: 400 }) : Response.json(released));
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<RunQuestions run="demo-1" />);
  await user.click(await screen.findByRole("button", { name: "Correct…" }));
  await user.type(screen.getByRole("textbox", { name: /Something else to follow/ }), "Late");
  await user.click(screen.getByRole("button", { name: "Record correction" }));
  expect(await screen.findByText(/Use rework once the draft is published/)).toBeVisible();
  expect(screen.getByRole("textbox", { name: /Something else to follow/ })).toHaveValue("Late");
});

it("offers no correction when the run takes none", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ ...released, can_correct: false })));
  renderWithToasts(<RunQuestions run="demo-1" />);
  expect(await screen.findByText("Answered")).toBeVisible();
  expect(screen.queryByRole("button", { name: "Correct…" })).toBeNull();
});
