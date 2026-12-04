import { fireEvent, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useState } from "react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Button } from "../Button";
import { Link } from "../Link";
import { Menu, type MenuItem } from "../Menu";
import { TagInput } from "../TagInput";

afterEach(() => {
  vi.restoreAllMocks();
});

describe("Link", () => {
  it("is an inline link in running text by default, and stays in this tab", () => {
    render(
      <p>
        Read <Link href="/runs/0413/plan">the plan</Link> first.
      </p>,
    );
    const link = screen.getByRole("link", { name: "the plan" });
    expect(link).toHaveAttribute("href", "/runs/0413/plan");
    expect(link).toHaveAttribute("data-variant", "inline");
    expect(link).not.toHaveAttribute("target");
    expect(link).not.toHaveAttribute("rel");
  });

  it("opens another origin in a new tab and says where it goes", () => {
    render(
      <Link href="https://forge.example.com/acme/storefront/pull/42" variant="standalone">
        Open pull request
      </Link>,
    );
    const link = screen.getByRole("link", { name: "Open pull request forge.example.com (opens in a new tab)" });
    expect(link).toHaveAttribute("target", "_blank");
    expect(link).toHaveAttribute("rel", "noopener noreferrer");
    expect(link).toHaveAttribute("data-variant", "standalone");
    expect(screen.getByText("forge.example.com")).toBeInTheDocument();
  });

  it("treats a same-origin absolute URL as in-app, unless told it is external", () => {
    const here = `${window.location.origin}/runs`;
    const { rerender } = render(<Link href={here}>Runs</Link>);
    expect(screen.getByRole("link", { name: "Runs" })).not.toHaveAttribute("target");
    rerender(
      <Link href="/docs/forge.md" external>
        Forge guide
      </Link>,
    );
    const link = screen.getByRole("link", { name: "Forge guide (opens in a new tab)" });
    expect(link).toHaveAttribute("target", "_blank");
    expect(link).toHaveAttribute("rel", "noopener noreferrer");
    rerender(
      <Link href="https://forge.example.com/acme" external={false}>
        Acme
      </Link>,
    );
    expect(screen.getByRole("link", { name: "Acme" })).not.toHaveAttribute("target");
  });

  it("refuses a javascript: URL: the label is plain text and the console says why", () => {
    const error = vi.spyOn(console, "error").mockImplementation(() => undefined);
    render(<Link href={" JavaScript:alert(1)"}>Run this</Link>);
    expect(screen.queryByRole("link")).not.toBeInTheDocument();
    expect(screen.getByText("Run this")).toBeInTheDocument();
    expect(error).toHaveBeenCalledWith(expect.stringContaining("refused"));
  });

  it.each(["data:text/html,<p>hi</p>", "VBScript:msgbox(1)"])("refuses %s too", (href) => {
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    render(<Link href={href}>Open</Link>);
    expect(screen.queryByRole("link")).not.toBeInTheDocument();
  });

  it("calls onClick for in-app navigation", async () => {
    const onClick = vi.fn((event: { preventDefault: () => void }) => event.preventDefault());
    render(
      <Link href="/runs/0413" variant="standalone" onClick={onClick}>
        Open run 0413
      </Link>,
    );
    await userEvent.click(screen.getByRole("link", { name: "Open run 0413" }));
    expect(onClick).toHaveBeenCalledOnce();
  });

  it("is reachable by keyboard", async () => {
    render(<Link href="/runs">Runs</Link>);
    await userEvent.tab();
    expect(screen.getByRole("link", { name: "Runs" })).toHaveFocus();
  });

  it("has no accessibility violations", async () => {
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    const { container } = render(
      <div>
        <p>
          Read <Link href="/plan">the plan</Link> or the <Link href="https://docs.example.org/guide">guide</Link>.
        </p>
        <Link href="https://forge.example.com/acme/storefront/pull/42" variant="standalone">
          Open pull request
        </Link>
        <Link href="javascript:void(0)">Refused</Link>
      </div>,
    );
    await expectNoA11yViolations(container);
  });
});

const runItems = (onSelect: (id: string) => void): MenuItem[] => [
  { id: "retry", label: "Retry gate", icon: "check", onSelect: () => onSelect("retry") },
  { id: "copy", label: "Copy run id", icon: "copy", onSelect: () => onSelect("copy") },
  { id: "approve", label: "Approve plan", disabled: true, onSelect: () => onSelect("approve") },
  { id: "abort", label: "Abort run", tone: "danger", onSelect: () => onSelect("abort") },
];

function MenuHarness({ onSelect = () => undefined }: { onSelect?: (id: string) => void }) {
  return (
    <>
      <Menu label="Actions for run 0413" items={runItems(onSelect)} />
      <Button>After</Button>
    </>
  );
}

describe("Menu", () => {
  it("is a closed menu button at rest", () => {
    render(<MenuHarness />);
    const trigger = screen.getByRole("button", { name: "Actions for run 0413" });
    expect(trigger).toHaveAttribute("aria-haspopup", "menu");
    expect(trigger).toHaveAttribute("aria-expanded", "false");
    expect(screen.queryByRole("menu")).not.toBeInTheDocument();
  });

  it("opens on click, focuses the first item, selects and returns focus", async () => {
    const onSelect = vi.fn();
    render(<MenuHarness onSelect={onSelect} />);
    const trigger = screen.getByRole("button", { name: "Actions for run 0413" });
    await userEvent.click(trigger);
    expect(trigger).toHaveAttribute("aria-expanded", "true");
    const menu = screen.getByRole("menu", { name: "Actions for run 0413" });
    expect(trigger).toHaveAttribute("aria-controls", menu.id);
    expect(screen.getByRole("menuitem", { name: "Retry gate" })).toHaveFocus();
    await userEvent.click(screen.getByRole("menuitem", { name: "Copy run id" }));
    expect(onSelect).toHaveBeenCalledWith("copy");
    expect(screen.queryByRole("menu")).not.toBeInTheDocument();
    expect(trigger).toHaveFocus();
  });

  it("shows danger and disabled items; a disabled item cannot be chosen", async () => {
    const onSelect = vi.fn();
    render(<MenuHarness onSelect={onSelect} />);
    await userEvent.click(screen.getByRole("button", { name: "Actions for run 0413" }));
    expect(screen.getByRole("menuitem", { name: "Abort run" })).toHaveAttribute("data-tone", "danger");
    const approve = screen.getByRole("menuitem", { name: "Approve plan" });
    expect(approve).toBeDisabled();
    await userEvent.click(approve);
    expect(onSelect).not.toHaveBeenCalled();
    expect(screen.getByRole("menu")).toBeInTheDocument();
  });

  it.each([
    ["{Enter}", "Retry gate"],
    [" ", "Retry gate"],
    ["{ArrowDown}", "Retry gate"],
    ["{ArrowUp}", "Abort run"],
  ])("opens with %s on the first or last item", async (key, focused) => {
    render(<MenuHarness />);
    await userEvent.tab();
    await userEvent.keyboard(key);
    expect(screen.getByRole("menu")).toBeInTheDocument();
    expect(screen.getByRole("menuitem", { name: focused })).toHaveFocus();
  });

  it("moves with arrows, Home and End, skipping disabled items and wrapping", async () => {
    render(<MenuHarness />);
    await userEvent.tab();
    await userEvent.keyboard("{ArrowDown}");
    const item = (name: string) => screen.getByRole("menuitem", { name });
    await userEvent.keyboard("{ArrowDown}");
    expect(item("Copy run id")).toHaveFocus();
    await userEvent.keyboard("{ArrowDown}");
    expect(item("Abort run")).toHaveFocus();
    await userEvent.keyboard("{ArrowDown}");
    expect(item("Retry gate")).toHaveFocus();
    await userEvent.keyboard("{ArrowUp}");
    expect(item("Abort run")).toHaveFocus();
    await userEvent.keyboard("{ArrowUp}");
    expect(item("Copy run id")).toHaveFocus();
    await userEvent.keyboard("{Home}");
    expect(item("Retry gate")).toHaveFocus();
    await userEvent.keyboard("{End}");
    expect(item("Abort run")).toHaveFocus();
  });

  it("selects with Enter and returns focus to the button", async () => {
    const onSelect = vi.fn();
    render(<MenuHarness onSelect={onSelect} />);
    await userEvent.tab();
    await userEvent.keyboard("{ArrowUp}{Enter}");
    expect(onSelect).toHaveBeenCalledWith("abort");
    expect(screen.queryByRole("menu")).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Actions for run 0413" })).toHaveFocus();
  });

  it("closes on Escape and returns focus to the button", async () => {
    render(<MenuHarness />);
    await userEvent.tab();
    await userEvent.keyboard("{ArrowDown}{Escape}");
    expect(screen.queryByRole("menu")).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Actions for run 0413" })).toHaveFocus();
  });

  it("closes on Tab, and focus moves on", async () => {
    render(<MenuHarness />);
    await userEvent.tab();
    await userEvent.keyboard("{ArrowDown}");
    await userEvent.tab();
    expect(screen.queryByRole("menu")).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: "After" })).toHaveFocus();
  });

  it("closes on Shift+Tab, back on its button", async () => {
    render(<MenuHarness />);
    await userEvent.tab();
    await userEvent.keyboard("{ArrowDown}");
    await userEvent.tab({ shift: true });
    expect(screen.queryByRole("menu")).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Actions for run 0413" })).toHaveFocus();
  });

  it("closes on a click outside, and on a second click of its button", async () => {
    render(<MenuHarness />);
    const trigger = screen.getByRole("button", { name: "Actions for run 0413" });
    await userEvent.click(trigger);
    fireEvent.pointerDown(document.body);
    expect(screen.queryByRole("menu")).not.toBeInTheDocument();
    await userEvent.click(trigger);
    expect(screen.getByRole("menu")).toBeInTheDocument();
    await userEvent.click(trigger);
    expect(screen.queryByRole("menu")).not.toBeInTheDocument();
  });

  it("takes a trigger size and tone, and can be disabled", () => {
    render(<Menu label="Order actions" items={runItems(() => undefined)} size="sm" tone="secondary" disabled />);
    const trigger = screen.getByRole("button", { name: "Order actions" });
    expect(trigger).toHaveAttribute("data-size", "sm");
    expect(trigger).toHaveAttribute("data-tone", "secondary");
    expect(trigger).toBeDisabled();
  });

  it("has no accessibility violations, closed and open", async () => {
    const { container } = render(<MenuHarness />);
    await expectNoA11yViolations(container);
    await userEvent.click(screen.getByRole("button", { name: "Actions for run 0413" }));
    await expectNoA11yViolations(container);
  });
});

function ControlledTags({ onChange }: { onChange: (next: string[]) => void }) {
  const [tags, setTags] = useState(["alice"]);
  return (
    <TagInput
      label="Authors"
      value={tags}
      onChange={(next) => {
        setTags(next);
        onChange(next);
      }}
    />
  );
}

describe("TagInput", () => {
  it("is labelled and described like a TextField", () => {
    render(<TagInput label="Paths" hint="Globs, for example src/**." data defaultValue={["src/**"]} id="paths" />);
    const input = screen.getByRole("textbox", { name: "Paths" });
    expect(input).toHaveAttribute("id", "paths");
    expect(input).toHaveAccessibleDescription("Globs, for example src/**.");
    expect(screen.getByRole("list", { name: "Paths" })).toHaveTextContent("src/**");
    expect(screen.getByRole("button", { name: "Remove Paths: src/**" })).toBeInTheDocument();
  });

  it("adds with Enter and comma, trims, and skips empty values and duplicates", async () => {
    const onChange = vi.fn();
    render(<TagInput label="Labels" onChange={onChange} />);
    const input = screen.getByRole("textbox", { name: "Labels" });
    await userEvent.type(input, "  needs-review {Enter}");
    expect(onChange).toHaveBeenLastCalledWith(["needs-review"]);
    expect(input).toHaveValue("");
    await userEvent.type(input, "backend,");
    expect(onChange).toHaveBeenLastCalledWith(["needs-review", "backend"]);
    expect(input).toHaveValue("");
    await userEvent.type(input, "   {Enter}");
    await userEvent.type(input, "backend{Enter}");
    expect(onChange).toHaveBeenCalledTimes(2);
    expect(screen.getByRole("status")).toHaveTextContent("backend already in the list.");
    expect(screen.getAllByRole("listitem")).toHaveLength(2);
  });

  it("adds every piece of a pasted list", async () => {
    const onChange = vi.fn();
    render(<TagInput label="Authors" defaultValue={["alice"]} onChange={onChange} />);
    const input = screen.getByRole("textbox", { name: "Authors" });
    await userEvent.click(input);
    await userEvent.paste("bob, carol,alice");
    expect(onChange).toHaveBeenLastCalledWith(["alice", "bob", "carol"]);
    expect(input).toHaveValue("");
    expect(screen.getByRole("status")).toHaveTextContent("Added bob, carol. alice already in the list.");
  });

  it("removes with its button and with Backspace on an empty input, and announces it", async () => {
    const onChange = vi.fn();
    render(<TagInput label="Authors" defaultValue={["alice", "bob", "carol"]} onChange={onChange} />);
    await userEvent.click(screen.getByRole("button", { name: "Remove Authors: bob" }));
    expect(onChange).toHaveBeenLastCalledWith(["alice", "carol"]);
    expect(screen.getByRole("status")).toHaveTextContent("Removed bob.");
    const input = screen.getByRole("textbox", { name: "Authors" });
    expect(input).toHaveFocus();
    await userEvent.keyboard("{Backspace}");
    expect(onChange).toHaveBeenLastCalledWith(["alice"]);
    expect(screen.getByRole("status")).toHaveTextContent("Removed carol.");
  });

  it("keeps a tag typed before focus leaves", async () => {
    const onChange = vi.fn();
    render(<TagInput label="Labels" onChange={onChange} />);
    await userEvent.type(screen.getByRole("textbox", { name: "Labels" }), "docs");
    await userEvent.tab();
    expect(onChange).toHaveBeenLastCalledWith(["docs"]);
  });

  it("works controlled", async () => {
    const onChange = vi.fn();
    render(<ControlledTags onChange={onChange} />);
    await userEvent.type(screen.getByRole("textbox", { name: "Authors" }), "bob{Enter}");
    expect(onChange).toHaveBeenLastCalledWith(["alice", "bob"]);
    expect(screen.getAllByRole("listitem")).toHaveLength(2);
  });

  it("refuses a tag that fails validation and shows why as the field error", async () => {
    const onChange = vi.fn();
    const validate = (tag: string) => (tag.startsWith("/") ? "Write paths relative to the repository root." : undefined);
    render(<TagInput label="Paths" data validate={validate} onChange={onChange} />);
    const input = screen.getByRole("textbox", { name: "Paths" });
    await userEvent.type(input, "/src/**{Enter}");
    expect(onChange).not.toHaveBeenCalled();
    expect(input).toHaveValue("/src/**");
    expect(input).toBeInvalid();
    expect(input).toHaveAccessibleDescription("Write paths relative to the repository root.");
    await userEvent.clear(input);
    expect(input).not.toBeInvalid();
    await userEvent.type(input, "src/**{Enter}");
    expect(onChange).toHaveBeenLastCalledWith(["src/**"]);
  });

  it("shows a given error, required and disabled", () => {
    render(
      <>
        <TagInput label="Authors" error="Add at least one author." required />
        <TagInput label="Labels" defaultValue={["docs"]} disabled />
      </>,
    );
    const authors = screen.getByRole("textbox", { name: /Authors/ });
    expect(authors).toBeInvalid();
    expect(authors).toBeRequired();
    expect(authors).toHaveAccessibleDescription("Add at least one author.");
    expect(screen.getByText("(required)")).toBeInTheDocument();
    expect(screen.getByRole("textbox", { name: "Labels" })).toBeDisabled();
    expect(screen.getByRole("button", { name: "Remove Labels: docs" })).toBeDisabled();
  });

  it("can hide its label", () => {
    render(<TagInput label="Filter by label" labelHidden placeholder="Add a label" />);
    expect(screen.getByRole("textbox", { name: "Filter by label" })).toHaveAttribute("placeholder", "Add a label");
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <>
        <TagInput label="Authors" defaultValue={["alice", "bob"]} hint="Usernames on the forge." />
        <TagInput label="Paths" data error="Write paths relative to the repository root." />
        <TagInput label="Labels" disabled defaultValue={["docs"]} />
      </>,
    );
    await expectNoA11yViolations(container);
  });
});
