import { render, screen } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import { QAOrderEditor } from "./QAOrderEditor";
import { ReviewOrderEditor } from "./ReviewOrderEditor";

it("focuses a Code Review submission error", () => {
  render(<ReviewOrderEditor busy={false} error="Could not save the review order." onCancel={vi.fn()} onSave={vi.fn()} />);
  expect(screen.getByRole("alert")).toHaveTextContent("Could not save the review order.");
  expect(screen.getByRole("alert")).toHaveFocus();
});

it("focuses a Manual QA submission error", () => {
  render(<QAOrderEditor busy={false} error="Could not save the QA order." onCancel={vi.fn()} onSave={vi.fn()} />);
  expect(screen.getByRole("alert")).toHaveTextContent("Could not save the QA order.");
  expect(screen.getByRole("alert")).toHaveFocus();
});
