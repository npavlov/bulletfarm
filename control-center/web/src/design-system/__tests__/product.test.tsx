import { act, fireEvent, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Button } from "../Button";
import { DeviceRow } from "../DeviceRow";
import { PairDevice } from "../PairDevice";
import { PlanView, type PlanUnit } from "../PlanView";
import { productSpecimens } from "../showcase/specimens-product";

afterEach(() => {
  vi.useRealTimers();
});

const api: PlanUnit = { id: "u1", title: "Magic-link endpoint", surface: "api/auth", acceptance: ["A link works once"] };
const web: PlanUnit = { id: "u2", title: "Sign-in screen", surface: "web/sign-in" };
const e2e: PlanUnit = { id: "u3", title: "End-to-end test", needs: ["u1", "u2"], acceptance: ["Signs in", "Signs out"] };
const units = [api, web, e2e];

describe("PlanView", () => {
  it("shows crew, budget and units in order, with what each needs and its acceptance", async () => {
    const { container } = render(
      <PlanView
        crew={{ kind: "hands", count: 3 }}
        budget={240000}
        summary="Replace passwords with an email link."
        units={units}
        notNeeded={[{ what: "Database migration", why: "The column exists already." }]}
        actions={<Button tone="primary">Approve plan</Button>}
      />,
    );
    const plan = screen.getByRole("region", { name: "Plan" });
    expect(plan).toHaveTextContent("Architect + 3 hands");
    expect(plan).toHaveTextContent("240,000 tok");
    expect(plan).toHaveTextContent("Replace passwords with an email link.");

    const list = screen.getByRole("list", { name: "Units" });
    expect(list.tagName).toBe("OL");
    const items = within(list).getAllByRole("listitem").filter((li) => li.parentElement === list);
    expect(items).toHaveLength(3);
    expect(items[0]).toHaveTextContent("u1");
    expect(items[0]).toHaveTextContent("api/auth · starts first");
    expect(items[2]).toHaveTextContent("needs u1, u2");
    expect(screen.getByRole("list", { name: "Acceptance for u3" }).children).toHaveLength(2);

    const skipped = screen.getByRole("list", { name: "Not needed" });
    expect(skipped).toHaveTextContent("Database migration");
    expect(skipped).toHaveTextContent("The column exists already.");
    expect(screen.getByRole("button", { name: "Approve plan" })).toBeInTheDocument();
    expect(screen.queryByText(/passed|running/)).not.toBeInTheDocument();
    await expectNoA11yViolations(container);
  });

  it("shows the selected specialist, Tester and protection criteria", () => {
    render(<PlanView crew={{ kind: "hands", count: 1 }} units={[{
      ...api,
      role: "security",
      tester: true,
      securityAcceptance: ["Another account cannot request this link"],
    }]} />);
    expect(screen.getByRole("region", { name: "Plan" })).toHaveTextContent("Security Hand · independent Tester · api/auth");
    expect(screen.getByRole("list", { name: "Security acceptance for u1" })).toHaveTextContent("Another account cannot request this link");
  });

  it("shows unit statuses once the run is going, in words", () => {
    render(
      <PlanView
        crew={{ kind: "hands", count: 1 }}
        units={[
          { ...api, tone: "ok", status: "passed" },
          { ...web, tone: "wait" },
          { ...e2e, status: "queued" },
        ]}
      />,
    );
    expect(screen.getByRole("region", { name: "Plan" })).toHaveTextContent("Architect + 1 hand");
    expect(screen.getByText("passed")).toHaveAttribute("data-tone", "ok");
    expect(screen.getByText("in motion")).toHaveAttribute("data-tone", "wait");
    expect(screen.getByText("queued")).toHaveAttribute("data-tone", "idle");
  });

  it("says when one agent implements the whole spec", () => {
    render(<PlanView crew={{ kind: "single" }} units={[api]} />);
    const plan = screen.getByRole("region", { name: "Plan" });
    expect(plan).toHaveTextContent("1 hand, whole spec");
    expect(plan).not.toHaveTextContent("Budget");
    expect(screen.queryByRole("list", { name: "Not needed" })).not.toBeInTheDocument();
  });

  it("says when there is no plan yet", async () => {
    const { container } = render(<PlanView crew={{ kind: "single" }} units={[]} />);
    expect(screen.getByText("The architect has not written the design yet.")).toBeInTheDocument();
    expect(screen.queryByRole("list")).not.toBeInTheDocument();
    await expectNoA11yViolations(container);
  });
});

/** 25 × 25 with a dark top row and a dark left column. */
const modules = Array.from({ length: 25 }, (_, y) => Array.from({ length: 25 }, (_, x) => y === 0 || x === 0));

describe("PairDevice", () => {
  it("draws the QR code at a whole-number scale with a quiet zone", () => {
    render(<PairDevice modules={modules} link="https://farm.example.net/pair#K7Q49X" code="K7Q49X" expiresAt={Date.now() + 60000} />);
    const qr = screen.getByRole("img", { name: "QR code for the pairing link" });
    expect(qr).toHaveAttribute("viewBox", "0 0 33 33");
    expect(qr).toHaveAttribute("width", "198");
    expect(qr).toHaveAttribute("shape-rendering", "crispEdges");
    const d = qr.querySelector("path")?.getAttribute("d") ?? "";
    expect(d.startsWith("M4 4h25v1h-25z")).toBe(true);
    expect(d).toContain("M4 5h1v1h-1z");
  });

  it("shows the grouped code and the link, and counts down every second", () => {
    vi.useFakeTimers();
    let t = 1_000_000;
    render(
      <PairDevice
        modules={modules}
        link="https://farm.example.net/pair#K7Q49X"
        code="K7Q49X"
        expiresAt={t + 272_000}
        now={() => t}
      />,
    );
    expect(screen.getByText("K7Q-49X")).toBeInTheDocument();
    expect(screen.getByRole("region", { name: "Pairing link" })).toHaveTextContent("https://farm.example.net/pair#K7Q49X");
    expect(screen.getByRole("button", { name: "Copy" })).toBeInTheDocument();
    const timer = screen.getByRole("timer");
    expect(timer).toHaveTextContent("Expires in 4:32");
    expect(timer).toHaveAttribute("aria-live", "off");
    expect(timer).not.toHaveAttribute("data-urgent");

    act(() => {
      t += 1000;
      vi.advanceTimersByTime(1000);
    });
    expect(timer).toHaveTextContent("Expires in 4:31");

    act(() => {
      t += 212_000;
      vi.advanceTimersByTime(1000);
    });
    expect(timer).toHaveTextContent("Expires in 0:59");
    expect(timer).toHaveAttribute("data-urgent", "true");
    expect(screen.getByText("expires soon")).toHaveAttribute("data-tone", "wait");
  });

  it("hides the QR code, link and code when it expires, offers a new code, and comes back when renewed", () => {
    vi.useFakeTimers();
    let t = 5_000_000;
    const onRenew = vi.fn();
    const props = { modules, link: "https://farm.example.net/pair#K7Q49X", now: () => t, onRenew };
    const { rerender } = render(<PairDevice {...props} code="K7Q49X" expiresAt={t + 2000} />);
    expect(screen.getByRole("timer")).toHaveTextContent("Expires in 0:02");

    act(() => {
      t += 2000;
      vi.advanceTimersByTime(2000);
    });
    expect(screen.queryByRole("img")).not.toBeInTheDocument();
    expect(screen.queryByRole("timer")).not.toBeInTheDocument();
    expect(screen.queryByText("K7Q-49X")).not.toBeInTheDocument();
    expect(screen.queryByText(/pair#K7Q49X/)).not.toBeInTheDocument();
    expect(screen.getByText("expired")).toHaveAttribute("data-tone", "idle");
    expect(screen.getByRole("status")).toHaveTextContent("The pairing code has expired.");
    expect(vi.getTimerCount()).toBe(0);

    fireEvent.click(screen.getByRole("button", { name: "New code" }));
    expect(onRenew).toHaveBeenCalledOnce();

    rerender(<PairDevice {...props} code="K7Q49X" expiresAt={t} renewing />);
    expect(screen.getByRole("button", { name: "New code" })).toHaveAttribute("aria-busy", "true");

    rerender(<PairDevice {...props} code="M2R8TW" expiresAt={t + 300_000} />);
    expect(screen.getByRole("img", { name: "QR code for the pairing link" })).toBeInTheDocument();
    expect(screen.getByText("M2R-8TW")).toBeInTheDocument();
    expect(screen.getByRole("timer")).toHaveTextContent("Expires in 5:00");
  });

  it("stops counting when it unmounts", () => {
    vi.useFakeTimers();
    const { unmount } = render(<PairDevice modules={modules} link="https://farm.example.net/pair" code="K7Q49X" expiresAt={Date.now() + 60000} />);
    expect(vi.getTimerCount()).toBe(1);
    unmount();
    expect(vi.getTimerCount()).toBe(0);
  });

  it("has no accessibility violations, live and expired", async () => {
    const now = () => 1000;
    const { container, rerender } = render(
      <PairDevice modules={modules} link="https://farm.example.net/pair" code="K7Q49X" expiresAt={200_000} now={now} />,
    );
    await expectNoA11yViolations(container);
    rerender(<PairDevice modules={modules} link="https://farm.example.net/pair" code="K7Q49X" expiresAt={0} now={now} onRenew={() => undefined} />);
    await expectNoA11yViolations(container);
  });
});

describe("DeviceRow", () => {
  it("shows the device, and revokes it only after confirming", async () => {
    const onRevoke = vi.fn();
    render(<DeviceRow name="Work laptop" pairedAt="28 Nov, 09:42" lastSeen="3 Dec, 18:05" address="198.51.100.7" onRevoke={onRevoke} />);
    const row = screen.getByRole("article", { name: "Work laptop" });
    expect(row).toHaveTextContent("Paired 28 Nov, 09:42 · last seen 3 Dec, 18:05 · 198.51.100.7");
    expect(screen.queryByText("this device")).not.toBeInTheDocument();

    const revoke = screen.getByRole("button", { name: "Revoke" });
    expect(revoke).toHaveAttribute("data-tone", "danger");
    await userEvent.click(revoke);
    const dialog = screen.getByRole("dialog", { name: "REVOKE DEVICE?" });
    expect(dialog).toHaveTextContent("Work laptop loses access at once. Pair it again to bring it back.");
    expect(within(dialog).getByRole("button", { name: "Cancel" })).toHaveFocus();

    await userEvent.click(within(dialog).getByRole("button", { name: "Cancel" }));
    expect(onRevoke).not.toHaveBeenCalled();
    expect(dialog).not.toHaveAttribute("open");

    await userEvent.click(revoke);
    await userEvent.click(within(dialog).getByRole("button", { name: "Revoke device" }));
    expect(onRevoke).toHaveBeenCalledOnce();
    expect(dialog).not.toHaveAttribute("open");
  });

  it("stays open and busy while a returned promise runs, and closes when it resolves", async () => {
    let resolve: () => void = () => undefined;
    const onRevoke = vi.fn(() => new Promise<void>((r) => (resolve = r)));
    render(<DeviceRow name="Pixel phone" pairedAt="2 Dec, 14:10" onRevoke={onRevoke} />);
    await userEvent.click(screen.getByRole("button", { name: "Revoke" }));
    const dialog = screen.getByRole("dialog");
    await userEvent.click(within(dialog).getByRole("button", { name: "Revoke device" }));
    expect(within(dialog).getByRole("button", { name: "Revoke device" })).toHaveAttribute("aria-busy", "true");
    expect(dialog).toHaveAttribute("open");
    await act(async () => {
      resolve();
    });
    expect(dialog).not.toHaveAttribute("open");
  });

  it("stays open when the revoke fails", async () => {
    const onRevoke = vi.fn(() => Promise.reject(new Error("offline")));
    render(<DeviceRow name="Pixel phone" pairedAt="2 Dec, 14:10" onRevoke={onRevoke} />);
    await userEvent.click(screen.getByRole("button", { name: "Revoke" }));
    const dialog = screen.getByRole("dialog");
    await userEvent.click(within(dialog).getByRole("button", { name: "Revoke device" }));
    expect(dialog).toHaveAttribute("open");
    expect(within(dialog).getByRole("button", { name: "Revoke device" })).not.toHaveAttribute("aria-busy");
  });

  it("marks this device and warns before revoking it", async () => {
    render(<DeviceRow name="Pixel phone" pairedAt="2 Dec, 14:10" current onRevoke={() => undefined} />);
    expect(screen.getByRole("article", { name: "Pixel phone, this device" })).toBeInTheDocument();
    expect(screen.getByText("this device")).toHaveAttribute("data-tone", "idle");
    await userEvent.click(screen.getByRole("button", { name: "Revoke" }));
    expect(screen.getByRole("dialog")).toHaveTextContent("This is the device you are using now. Pixel phone loses access at once.");
  });

  it("shows a revoke in progress", () => {
    render(<DeviceRow name="Old tablet" pairedAt="14 Jul, 20:31" revoking onRevoke={() => undefined} />);
    const revoke = screen.getByRole("button", { name: "Revoke" });
    expect(revoke).toHaveAttribute("aria-busy", "true");
    expect(revoke).toBeDisabled();
  });

  it("has no accessibility violations, with the dialog open", async () => {
    const { container } = render(
      <ul>
        <li>
          <DeviceRow name="Pixel phone" pairedAt="2 Dec, 14:10" address="192.0.2.14" current onRevoke={() => undefined} />
        </li>
        <li>
          <DeviceRow name="Work laptop" pairedAt="28 Nov, 09:42" onRevoke={() => undefined} />
        </li>
      </ul>,
    );
    await expectNoA11yViolations(container);
    await userEvent.click(within(screen.getByRole("article", { name: "Work laptop" })).getByRole("button", { name: "Revoke" }));
    await expectNoA11yViolations(container);
  });
});

describe("product specimens", () => {
  it("render every state without errors", () => {
    expect(productSpecimens.map((s) => s.name)).toEqual(["PlanView", "DesignDecision", "PairDevice", "DeviceRow"]);
    for (const specimen of productSpecimens) {
      const { unmount } = render(<>{specimen.render()}</>);
      unmount();
    }
  });
});
