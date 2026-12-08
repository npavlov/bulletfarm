import { act, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Banner, Disclosure, ErrorBoundary, RunTypeCard, Toast, ToastProvider, useToast } from "..";

const detail = "gc bulletfarm order list: exit status 1\nstore unavailable";

describe("Disclosure", () => {
  it("starts closed and opens from its native summary", async () => {
    const user = userEvent.setup();
    render(<Disclosure variant="inline" summary="CLI equivalent">bulletfarm order enable review-widgets</Disclosure>);
    const details = screen.getByText("CLI equivalent").closest("details");
    expect(details).not.toHaveAttribute("open");
    // A native <summary>: browsers make it focusable and toggle it with Enter and Space.
    expect(screen.getByText("CLI equivalent").closest("summary")).not.toBeNull();
    await user.click(screen.getByText("CLI equivalent"));
    expect(details).toHaveAttribute("open");
    await user.click(screen.getByText("CLI equivalent"));
    expect(details).not.toHaveAttribute("open");
  });

  it("can start open and has no accessibility violations", async () => {
    const { container } = render(<Disclosure summary="Limits" defaultOpen>Up to 5 reviews per check.</Disclosure>);
    expect(screen.getByText("Limits").closest("details")).toHaveAttribute("open");
    expect(screen.getByText("Up to 5 reviews per check.")).toBeVisible();
    await expectNoA11yViolations(container);
  });
});

describe("Banner detail", () => {
  it("keeps the message to one sentence and the detail collapsed", async () => {
    const { container } = render(<Banner tone="bad" detail={detail}>Gas City could not be read.</Banner>);
    const banner = screen.getByRole("alert");
    expect(banner).toHaveTextContent("Gas City could not be read.");
    const summary = within(banner).getByText("Technical details");
    expect(summary.closest("details")).not.toHaveAttribute("open");
    await userEvent.click(summary);
    expect(summary.closest("details")).toHaveAttribute("open");
    expect(within(banner).getByRole("region", { name: "Technical details" })).toHaveTextContent("store unavailable");
    await expectNoA11yViolations(container);
  });

  it("shows no disclosure without detail", () => {
    render(<Banner tone="bad">Gas City could not be read.</Banner>);
    expect(screen.queryByText("Technical details")).toBeNull();
  });
});

describe("Toast detail", () => {
  afterEach(() => vi.useRealTimers());

  it("renders detail under the message", () => {
    render(<Toast tone="bad" detail={detail}>Could not enable Code Review.</Toast>);
    expect(screen.getByRole("alert")).toHaveTextContent("Could not enable Code Review.");
    expect(screen.getByText("Technical details")).toBeInTheDocument();
  });

  it("passes detail through useToast().show", () => {
    function Trigger() {
      const toast = useToast();
      return <button type="button" onClick={() => toast.show("bad", "Could not save the automation.", { detail })}>Fail</button>;
    }
    render(<ToastProvider><Trigger /></ToastProvider>);
    act(() => screen.getByRole("button", { name: "Fail" }).click());
    const alert = screen.getByRole("alert");
    expect(alert).toHaveTextContent("Could not save the automation.");
    expect(within(alert).getByText("Technical details")).toBeInTheDocument();
  });
});

describe("ErrorBoundary", () => {
  function Breaks({ broken }: { broken: boolean }) {
    if (broken) throw new Error("Synthetic render failure");
    return <p>Healthy view</p>;
  }

  it("contains a crash, shows its detail and reloads the view", async () => {
    const consoleError = vi.spyOn(console, "error").mockImplementation(() => undefined);
    const user = userEvent.setup();
    const onError = vi.fn();
    const { rerender } = render(<ErrorBoundary view="Rules" onError={onError}><Breaks broken /></ErrorBoundary>);
    expect(screen.getByRole("heading", { name: "View failed" })).toBeVisible();
    expect(screen.getByText(/Rules stopped with an error/)).toBeVisible();
    expect(onError).toHaveBeenCalledTimes(1);
    await user.click(screen.getByText("Technical details"));
    expect(screen.getByText("Synthetic render failure")).toBeVisible();
    rerender(<ErrorBoundary view="Rules" onError={onError}><Breaks broken={false} /></ErrorBoundary>);
    await user.click(screen.getByRole("button", { name: "Reload view" }));
    expect(screen.getByText("Healthy view")).toBeVisible();
    consoleError.mockRestore();
  });

  it("retries when the reset key changes", () => {
    const consoleError = vi.spyOn(console, "error").mockImplementation(() => undefined);
    const { rerender } = render(<ErrorBoundary resetKey="rules"><Breaks broken /></ErrorBoundary>);
    expect(screen.getByRole("heading", { name: "View failed" })).toBeVisible();
    rerender(<ErrorBoundary resetKey="history"><Breaks broken={false} /></ErrorBoundary>);
    expect(screen.getByText("Healthy view")).toBeVisible();
    consoleError.mockRestore();
  });
});

describe("RunTypeCard trigger", () => {
  it("names an automation's trigger before its result", async () => {
    const { container } = render(<RunTypeCard kind="qa" description="Tests the finished feature hands-on."
      trigger="A draft PR/MR becomes ready for review." result="A QA report on the run." />);
    const card = screen.getByRole("button", { name: /AI Manual QA/ });
    expect(card).toHaveTextContent(/Trigger: A draft PR\/MR becomes ready for review\.\s*Result: A QA report on the run\./);
    await expectNoA11yViolations(container);
  });
});
