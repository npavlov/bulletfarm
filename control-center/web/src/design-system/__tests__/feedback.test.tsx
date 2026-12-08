import { act, fireEvent, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useState } from "react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Banner, Button, ConfirmDialog, Dialog, Loader, Toast, ToastProvider, useToast } from "..";

afterEach(() => {
  vi.useRealTimers();
});

describe("Banner", () => {
  it.each([
    ["wait", "Heads up", "status"],
    ["bad", "Problem", "alert"],
    ["idle", "Note", "status"],
  ] as const)("%s says %s and is a %s", (tone, word, role) => {
    render(<Banner tone={tone}>The supervisor is not running.</Banner>);
    const banner = screen.getByRole(role);
    expect(banner).toHaveAttribute("data-tone", tone);
    expect(banner).toHaveTextContent(word);
    expect(banner).toHaveTextContent("The supervisor is not running.");
  });

  it("focuses a new or changed submission error", () => {
    const { rerender } = render(<Banner tone="bad" focusOnChange>First failure.</Banner>);
    expect(screen.getByRole("alert")).toHaveFocus();
    (screen.getByRole("alert") as HTMLElement).blur();
    rerender(<Banner tone="bad" focusOnChange>Second failure.</Banner>);
    expect(screen.getByRole("alert")).toHaveFocus();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <Banner tone="bad" action={<Button size="sm">Retry</Button>}>
        Broken.
      </Banner>,
    );
    await expectNoA11yViolations(container);
  });
});

describe("Loader", () => {
  it("announces what is loading", async () => {
    const { container } = render(
      <>
        <Loader label="Saving the order" />
        <Loader variant="block" label="Loading runs" />
      </>,
    );
    const statuses = screen.getAllByRole("status");
    expect(statuses[0]).toHaveTextContent("Saving the order");
    expect(statuses[1]).toHaveTextContent("Loading runs");
    await expectNoA11yViolations(container);
  });
});

function DialogHarness({ onClose = () => undefined }: { onClose?: () => void }) {
  const [open, setOpen] = useState(false);
  return (
    <>
      <Button onClick={() => setOpen(true)}>Open</Button>
      <Dialog
        open={open}
        title="EDIT ORDER"
        onClose={() => {
          setOpen(false);
          onClose();
        }}
        actions={<Button onClick={() => setOpen(false)}>Save order</Button>}
      >
        <p>Body</p>
      </Dialog>
    </>
  );
}

describe("Dialog", () => {
  it("opens as a modal named by its title, and closes", async () => {
    const onClose = vi.fn();
    render(<DialogHarness onClose={onClose} />);
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Open" }));
    const dialog = screen.getByRole("dialog", { name: "EDIT ORDER" });
    expect(dialog).toHaveAttribute("open");
    await userEvent.click(screen.getByRole("button", { name: "Close" }));
    expect(onClose).toHaveBeenCalledOnce();
    expect(dialog).not.toHaveAttribute("open");
  });

  it("closes on Escape (the cancel event)", async () => {
    const onClose = vi.fn();
    render(<DialogHarness onClose={onClose} />);
    await userEvent.click(screen.getByRole("button", { name: "Open" }));
    act(() => {
      screen.getByRole("dialog").dispatchEvent(new Event("cancel", { cancelable: true }));
    });
    expect(onClose).toHaveBeenCalledOnce();
  });

  it("can keep every dismissal route disabled during a commit", async () => {
    const onClose = vi.fn();
    render(<Dialog open dismissible={false} title="START RUN" onClose={onClose}>Dispatching.</Dialog>);
    const dialog = screen.getByRole("dialog");
    expect(screen.getByRole("button", { name: "Close" })).toBeDisabled();
    act(() => { dialog.dispatchEvent(new Event("cancel", { cancelable: true })); });
    await userEvent.click(dialog);
    expect(onClose).not.toHaveBeenCalled();
    expect(dialog).toHaveAttribute("open");
  });

  it("returns focus to the button that opened it after Escape, Close or an action", async () => {
    const user = userEvent.setup();
    render(<DialogHarness />);
    const opener = screen.getByRole("button", { name: "Open" });
    opener.focus();
    await user.keyboard("{Enter}");
    expect(screen.getByRole("dialog")).toHaveAttribute("open");
    screen.getByRole("button", { name: "Save order" }).focus();
    act(() => {
      screen.getByRole("dialog").dispatchEvent(new Event("cancel", { cancelable: true }));
    });
    expect(opener).toHaveFocus();
    await user.keyboard("{Enter}");
    await user.click(screen.getByRole("button", { name: "Close" }));
    expect(opener).toHaveFocus();
    await user.keyboard("{Enter}");
    await user.click(screen.getByRole("button", { name: "Save order" }));
    expect(opener).toHaveFocus();
  });

  it("returns focus to its opener when a screen removes it while open", async () => {
    function Mounted() {
      const [open, setOpen] = useState(false);
      return (
        <>
          <Button onClick={() => setOpen(true)}>New run</Button>
          {open && (
            <Dialog open title="NEW RUN" onClose={() => setOpen(false)}>
              <Button>Start</Button>
            </Dialog>
          )}
        </>
      );
    }
    const user = userEvent.setup();
    render(<Mounted />);
    const opener = screen.getByRole("button", { name: "New run" });
    opener.focus();
    await user.keyboard("{Enter}");
    screen.getByRole("button", { name: "Start" }).focus();
    act(() => {
      screen.getByRole("dialog").dispatchEvent(new Event("cancel", { cancelable: true }));
    });
    expect(screen.queryByRole("dialog")).toBeNull();
    expect(opener).toHaveFocus();
  });

  it("leaves focus alone when the person moved it elsewhere before the dialog closed", async () => {
    const user = userEvent.setup();
    render(<><DialogHarness /><Button>Elsewhere</Button></>);
    await user.click(screen.getByRole("button", { name: "Open" }));
    const elsewhere = screen.getByRole("button", { name: "Elsewhere", hidden: true });
    elsewhere.focus();
    act(() => {
      screen.getByRole("dialog").dispatchEvent(new Event("cancel", { cancelable: true }));
    });
    expect(elsewhere).toHaveFocus();
  });

  it("has no accessibility violations when open", async () => {
    const { container } = render(<DialogHarness />);
    await userEvent.click(screen.getByRole("button", { name: "Open" }));
    await expectNoA11yViolations(container);
  });
});

describe("ConfirmDialog", () => {
  it("names the thing, starts on Cancel when dangerous, and confirms", async () => {
    const onConfirm = vi.fn();
    const onCancel = vi.fn();
    render(
      <ConfirmDialog
        open
        tone="danger"
        title="ABORT RUN 0413?"
        confirmLabel="Abort run"
        onConfirm={onConfirm}
        onCancel={onCancel}
      >
        The hands stop now.
      </ConfirmDialog>,
    );
    expect(screen.getByRole("dialog", { name: "ABORT RUN 0413?" })).toHaveTextContent("The hands stop now.");
    expect(screen.getByRole("button", { name: "Cancel" })).toHaveFocus();
    const confirm = screen.getByRole("button", { name: "Abort run" });
    expect(confirm).toHaveAttribute("data-tone", "danger");
    await userEvent.click(confirm);
    expect(onConfirm).toHaveBeenCalledOnce();
    await userEvent.click(screen.getByRole("button", { name: "Cancel" }));
    expect(onCancel).toHaveBeenCalledOnce();
  });

  it("starts on the action when regular, and shows loading", () => {
    const { rerender } = render(
      <ConfirmDialog open title="APPROVE PLAN?" confirmLabel="Approve plan" onConfirm={() => undefined} onCancel={() => undefined}>
        Three hands start.
      </ConfirmDialog>,
    );
    expect(screen.getByRole("button", { name: "Approve plan" })).toHaveFocus();
    expect(screen.getByRole("button", { name: "Approve plan" })).toHaveAttribute("data-tone", "primary");
    rerender(
      <ConfirmDialog open loading title="APPROVE PLAN?" confirmLabel="Approve plan" onConfirm={() => undefined} onCancel={() => undefined}>
        Three hands start.
      </ConfirmDialog>,
    );
    expect(screen.getByRole("button", { name: "Approve plan" })).toHaveAttribute("aria-busy", "true");
    expect(screen.getByRole("button", { name: "Cancel" })).toBeDisabled();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <ConfirmDialog open tone="danger" title="REMOVE?" confirmLabel="Remove order" onConfirm={() => undefined} onCancel={() => undefined}>
        Code Review stops watching.
      </ConfirmDialog>,
    );
    await expectNoA11yViolations(container);
  });
});

function ToastButton({ tone }: { tone: "ok" | "bad" | "idle" }) {
  const toast = useToast();
  return <Button onClick={() => toast.show(tone, `It was ${tone}.`)}>Show {tone}</Button>;
}

describe("Toast", () => {
  it.each([
    ["ok", "Done", "status"],
    ["bad", "Failed", "alert"],
    ["idle", "Note", "status"],
  ] as const)("%s says %s", (tone, word, role) => {
    render(<Toast tone={tone}>Something happened.</Toast>);
    expect(screen.getByRole(role)).toHaveTextContent(`${word}Something happened.`);
  });

  it("shows through the provider, leaves on its own, and failures stay until dismissed", () => {
    vi.useFakeTimers();
    render(
      <ToastProvider>
        <ToastButton tone="ok" />
        <ToastButton tone="bad" />
      </ToastProvider>,
    );
    fireEvent.click(screen.getByRole("button", { name: "Show ok" }));
    fireEvent.click(screen.getByRole("button", { name: "Show bad" }));
    expect(screen.getByText("It was ok.")).toBeInTheDocument();
    act(() => {
      vi.advanceTimersByTime(7000);
    });
    expect(screen.queryByText("It was ok.")).not.toBeInTheDocument();
    expect(screen.getByText("It was bad.")).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "Dismiss" }));
    expect(screen.queryByText("It was bad.")).not.toBeInTheDocument();
  });

  it("refuses to work outside a provider", () => {
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    expect(() => render(<ToastButton tone="ok" />)).toThrow(/ToastProvider/);
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <ToastProvider>
        <Toast tone="ok" onDismiss={() => undefined}>
          Saved.
        </Toast>
      </ToastProvider>,
    );
    await expectNoA11yViolations(container);
  });
});
