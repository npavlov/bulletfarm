/*
 * Specimens for Link, Menu and TagInput, in the states they can be in.
 * Example data only.
 */
import { useState } from "react";
import { Mono, Row, Stack } from "..";
import { Link } from "../Link";
import { Menu, type MenuItem } from "../Menu";
import { TagInput } from "../TagInput";
import type { Specimen } from "./specimens";

const runActions = (onSelect: (label: string) => void): MenuItem[] => [
  { id: "open", label: "Open worktree", onSelect: () => onSelect("Open worktree") },
  { id: "copy", label: "Copy run id", icon: "copy", onSelect: () => onSelect("Copy run id") },
  { id: "approve", label: "Approve plan", icon: "check", disabled: true, onSelect: () => onSelect("Approve plan") },
  { id: "abort", label: "Abort run", icon: "close", tone: "danger", onSelect: () => onSelect("Abort run") },
];

function MenuDemo() {
  const [chosen, setChosen] = useState<string | null>(null);
  return (
    <Stack>
      <Row justify="between">
        <span>Run 0413 · Passwordless sign-in</span>
        <Menu label="Actions for run 0413" items={runActions(setChosen)} />
      </Row>
      <Row justify="between">
        <span>acme/storefront · Code Review automation</span>
        <Menu
          label="Actions for the acme/storefront automation"
          size="sm"
          tone="secondary"
          items={[
            { id: "edit", label: "Edit automation", onSelect: () => setChosen("Edit automation") },
            { id: "report", label: "Switch to report-only", onSelect: () => setChosen("Switch to report-only") },
            {
              id: "remove",
              label: "Remove automation: Code Review stops for acme/storefront",
              tone: "danger",
              onSelect: () => setChosen("Remove automation"),
            },
          ]}
        />
      </Row>
      <Row justify="between">
        <span>Run 0410 · harvested</span>
        <Menu label="Actions for run 0410" disabled items={runActions(setChosen)} />
      </Row>
      <span>Last chosen: {chosen ?? "nothing yet"}</span>
    </Stack>
  );
}

function TagInputDemo() {
  const [authors, setAuthors] = useState(["alice", "bob"]);
  return (
    <Stack>
      <TagInput
        label="Authors"
        hint="Usernames on the forge. Enter or a comma adds one."
        value={authors}
        onChange={setAuthors}
        placeholder="Add an author"
      />
      <TagInput
        label="Paths"
        data
        defaultValue={["src/**", "packages/checkout/**"]}
        placeholder="src/**"
        hint="Globs relative to the repository root."
        validate={(tag) => (tag.startsWith("/") ? "Write paths relative to the repository root, without a leading /." : undefined)}
      />
      <TagInput label="Labels" placeholder="needs-review" required />
      <TagInput label="Target branches" defaultValue={["main"]} error="Add at least one branch besides main." />
      <TagInput
        label="Skipped authors"
        defaultValue={[
          "release-automation-service-account-with-a-very-long-name",
          "dependency-updater",
          "docs-bot",
        ]}
      />
      <TagInput label="Labels to review" defaultValue={["docs", "chore"]} disabled />
      <TagInput label="Filter by label" labelHidden placeholder="Filter by label" />
    </Stack>
  );
}

export const actionsMoreSpecimens: Specimen[] = [
  {
    name: "Link",
    note: "Inline in running text, or standalone with a full tap target on phones. External links open a new tab and show the host. javascript: URLs are refused.",
    render: () => (
      <Stack>
        <span>
          The plan is written into <Link href="/runs/0413/spec">the spec file</Link> itself; see the{" "}
          <Link href="https://docs.example.org/bulletfarm/witness">Code Review guide</Link> for Code Review automations.
        </span>
        <Row>
          <Link href="https://forge.example.com/acme/storefront/pull/128" variant="standalone">
            Open pull request
          </Link>
          <Link href="/runs/0413" variant="standalone" onClick={(event) => event.preventDefault()}>
            Open run 0413
          </Link>
          <Link href="/docs/forge.md" variant="standalone" external>
            Forge guide
          </Link>
        </Row>
        <span>
          A long label wraps:{" "}
          <Link href="https://forge.example.com/acme/billing-service/merge_requests/57">
            Rate limit the public API so that one client cannot exhaust the shared worker pool
          </Link>
        </span>
        <span>
          Refused: <Link href="javascript:void(0)">shown as text</Link> — see <Mono>console</Mono> in development.
        </span>
      </Stack>
    ),
  },
  {
    name: "Menu",
    note: "Actions behind a \"more\" button. Arrows, Home and End move; Escape and Tab close; disabled items are skipped; danger items are rust and say what they destroy.",
    render: () => <MenuDemo />,
  },
  {
    name: "TagInput",
    note: "Lists in filters: authors, labels, path globs. Enter or a comma adds, Backspace removes the last, a pasted list is split. Validation, error, required, disabled, long tags.",
    render: () => <TagInputDemo />,
  },
];
