/*
 * The changed files viewer's pieces: ChangeTree, the Pill letter form, the
 * Diff variants (scope, actions, wrap, target lines, gaps, change steps) and
 * the gap arithmetic behind them.
 */
import { act, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { createRef, useState } from "react";
import { describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { ChangeTree } from "../ChangeTree";
import { orderChangeFiles, type ChangeTreeFile } from "../changeTreeModel";
import { Diff, type DiffHandle } from "../Diff";
import { findGaps, parsePatch, unchangedLines } from "../diffParse";
import { Pill } from "../Pill";

const files: ChangeTreeFile[] = [
  { id: "src/claims/handler.go", path: "src/claims/handler.go", status: "modified", added: 38, removed: 6, scope: "uncommitted" },
  { id: "src/claims/service.go", path: "src/claims/service.go", status: "modified", added: 21, removed: 4, viewed: true },
  { id: "src/claims/store.go", path: "src/claims/store.go", oldPath: "src/claims/repo.go", status: "renamed", added: 0, removed: 2, changedSinceViewed: true },
  { id: "api/openapi.yaml", path: "api/openapi.yaml", status: "modified", added: 40, removed: 3 },
  { id: "specs/claims/design.md", path: "specs/claims/design.md", status: "added", added: 120, removed: 0, scope: "untracked" },
  { id: "web/logo.png", path: "web/logo.png", status: "modified", binary: true },
  { id: "README.md", path: "README.md", status: "deleted", added: 0, removed: 9 },
];
const pinned = { label: "specs/claims", prefix: "specs/claims" };

function Tree({ groupBy = "folder", onSelect }: { groupBy?: "folder" | "flat"; onSelect?: (id: string) => void }) {
  const [selected, setSelected] = useState<string>();
  return (
    <ChangeTree
      label="Changed files"
      files={files}
      groupBy={groupBy}
      pinned={pinned}
      selectedId={selected}
      onSelect={(id) => {
        setSelected(id);
        onSelect?.(id);
      }}
    />
  );
}

describe("orderChangeFiles", () => {
  it("puts the pinned folder first, then folders before files, compressing single-child folders", () => {
    expect(orderChangeFiles(files, "folder", pinned).map((file) => file.path)).toEqual([
      "specs/claims/design.md",
      "api/openapi.yaml",
      "src/claims/handler.go",
      "src/claims/service.go",
      "src/claims/store.go",
      "web/logo.png",
      "README.md",
    ]);
  });

  it("sorts flat by path, the pinned files first", () => {
    expect(orderChangeFiles(files, "flat", pinned).map((file) => file.path)).toEqual([
      "specs/claims/design.md",
      "api/openapi.yaml",
      "README.md",
      "src/claims/handler.go",
      "src/claims/service.go",
      "src/claims/store.go",
      "web/logo.png",
    ]);
  });
});

describe("ChangeTree", () => {
  it("shows compressed folders with totals, and files with their status, counts, scope and viewed state", () => {
    render(<Tree />);
    const tree = screen.getByRole("tree", { name: "Changed files" });
    const rows = within(tree).getAllByRole("treeitem");
    expect(rows[0]).toHaveAccessibleName("specs/claims, 1 file, 120 added, 0 removed");
    expect(rows[0]).toHaveAttribute("aria-level", "1");
    expect(within(tree).getByRole("treeitem", { name: "src/claims/, 3 files, 59 added, 12 removed" })).toHaveAttribute("aria-expanded", "true");
    const handler = within(tree).getByRole("treeitem", { name: "src/claims/handler.go, modified, 38 added, 6 removed, not committed" });
    expect(handler).toHaveAttribute("aria-level", "2");
    expect(handler).toHaveTextContent("handler.go");
    expect(handler).toHaveAttribute("title", "src/claims/handler.go");
    expect(within(tree).getByRole("treeitem", { name: /service\.go, .*, viewed$/ })).toBeInTheDocument();
    expect(within(tree).getByRole("treeitem", { name: /store\.go, renamed from src\/claims\/repo\.go, .*, changed since viewed$/ })).toHaveTextContent("store.go ← repo.go");
    expect(within(tree).getByRole("treeitem", { name: "web/logo.png, modified, binary" })).toHaveTextContent("binary");
    expect(within(tree).getByRole("treeitem", { name: /README\.md, deleted/ })).toHaveAttribute("aria-level", "1");
  });

  it("moves with arrows, folds with Left and Right, and opens with Enter", async () => {
    const user = userEvent.setup();
    const onSelect = vi.fn();
    render(<Tree onSelect={onSelect} />);
    const tree = screen.getByRole("tree");
    const first = within(tree).getAllByRole("treeitem")[0] as HTMLElement;
    expect(first).toHaveAttribute("tabindex", "0");
    await user.tab();
    expect(first).toHaveFocus();
    await user.keyboard("{ArrowLeft}");
    expect(first).toHaveAttribute("aria-expanded", "false");
    expect(within(tree).queryByRole("treeitem", { name: /design\.md/ })).toBeNull();
    await user.keyboard("{ArrowRight}{ArrowRight}");
    const design = within(tree).getByRole("treeitem", { name: /design\.md/ });
    expect(design).toHaveFocus();
    await user.keyboard("{ArrowLeft}");
    expect(first).toHaveFocus();
    await user.keyboard("{End}{Enter}");
    expect(onSelect).toHaveBeenLastCalledWith("README.md");
    expect(within(tree).getByRole("treeitem", { name: /README\.md/ })).toHaveAttribute("aria-selected", "true");
    // Home, then past the pinned file and the api/ folder to its file.
    await user.keyboard("{Home}{ArrowDown}{ArrowDown}{ArrowDown} ");
    expect(onSelect).toHaveBeenLastCalledWith("api/openapi.yaml");
  });

  it("opens the folders of a selected file", async () => {
    const user = userEvent.setup();
    const { rerender } = render(<ChangeTree label="Changed files" files={files} onSelect={() => undefined} />);
    await user.click(screen.getByRole("treeitem", { name: /^src\/claims\/, 3 files/ }));
    expect(screen.queryByRole("treeitem", { name: /handler\.go/ })).toBeNull();
    rerender(<ChangeTree label="Changed files" files={files} selectedId="src/claims/handler.go" onSelect={() => undefined} />);
    expect(screen.getByRole("treeitem", { name: /handler\.go/ })).toHaveAttribute("aria-selected", "true");
  });

  it("is a listbox of paths when flat", () => {
    render(<Tree groupBy="flat" />);
    const list = screen.getByRole("listbox", { name: "Changed files" });
    expect(within(list).getAllByRole("option")).toHaveLength(files.length);
    expect(within(list).getByRole("option", { name: /^api\/openapi\.yaml/ })).toHaveTextContent("api/openapi.yaml");
  });

  it("says when there is nothing to show", () => {
    render(<ChangeTree label="Changed files" files={[]} onSelect={() => undefined} />);
    expect(screen.getByText("No files to show.")).toBeInTheDocument();
  });

  it("has no accessibility violations, as a tree and as a list", async () => {
    const { container } = render(
      <>
        <Tree />
        <Tree groupBy="flat" />
      </>,
    );
    await expectNoA11yViolations(container);
  });
});

describe("Pill letter form", () => {
  it("shows one letter and keeps the word as its name", async () => {
    const { container } = render(
      <>
        <Pill tone="ok" form="letter">added</Pill>
        <Pill tone="idle" form="letter" letter="b">binary file</Pill>
      </>,
    );
    const added = screen.getByTitle("added");
    expect(added).toHaveAttribute("data-form", "letter");
    expect(added).toHaveTextContent("Aadded");
    expect(within(added).getByText("A")).toHaveAttribute("aria-hidden", "true");
    expect(screen.getByTitle("binary file")).toHaveTextContent(/^B/);
    await expectNoA11yViolations(container);
  });
});

const twoHunks = "@@ -1,3 +1,4 @@\n a\n-b\n+B\n+C\n c\n@@ -20,3 +21,3 @@\n x\n-y\n+Y\n z\n";
const fullContext = `@@ -1,30 +1,31 @@\n${Array.from({ length: 30 }, (_, i) => (i === 1 ? "-b\n+B\n+C" : i === 20 ? "-y\n+Y" : ` old ${i + 1}`)).join("\n")}\n`;

describe("diff gaps", () => {
  it("finds the unchanged lines before, between and after hunks", () => {
    const hunks = parsePatch(twoHunks);
    expect(findGaps(hunks)).toEqual([
      { index: 1, oldFrom: 4, oldTo: 19, offset: 1 },
      { index: 2, oldFrom: 23, offset: 1 },
    ]);
    expect(findGaps(hunks, 30)).toEqual([
      { index: 1, oldFrom: 4, oldTo: 19, offset: 1 },
      { index: 2, oldFrom: 23, oldTo: 30, offset: 1 },
    ]);
    expect(findGaps(hunks, 22)).toHaveLength(1);
    expect(findGaps(parsePatch("@@ -5,2 +5,3 @@\n a\n+b\n c\n"))[0]).toEqual({ index: 0, oldFrom: 1, oldTo: 4, offset: 0 });
  });

  it("has no gaps in an added or deleted file", () => {
    expect(findGaps(parsePatch("@@ -0,0 +1,2 @@\n+a\n+b\n"))).toEqual([]);
    expect(findGaps(parsePatch("@@ -1,2 +0,0 @@\n-a\n-b\n"))).toEqual([]);
  });

  it("reads the unchanged lines and the old length from a full-context patch", () => {
    const { lines, oldTotal } = unchangedLines(fullContext);
    expect(oldTotal).toBe(30);
    expect(lines.get(10)).toBe("old 10");
    expect(lines.has(2)).toBe(false);
  });
});

describe("Diff viewer variants", () => {
  it("shows the scope and the actions in the header, and wraps on request", () => {
    const { rerender } = render(<Diff path="a.ts" patch={twoHunks} scope="uncommitted" actions={<button type="button">Copy path</button>} />);
    expect(screen.getByText("uncommitted")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Copy path" })).toBeInTheDocument();
    expect(screen.getByRole("table")).not.toHaveAttribute("data-wrap");
    rerender(<Diff path="a.ts" patch={twoHunks} wrap counts={{ added: 90, removed: 7 }} />);
    expect(screen.getByRole("table")).toHaveAttribute("data-wrap", "true");
    expect(screen.getByText("90 added, 7 removed")).toBeInTheDocument();
  });

  it("marks deep-linked lines and reports line clicks", async () => {
    const user = userEvent.setup();
    const onLineSelect = vi.fn();
    render(<Diff path="a.ts" patch={twoHunks} targetLines={{ side: "new", from: 2, to: 3 }} onLineSelect={onLineSelect} />);
    expect(screen.getByText("B").closest("tr")).toHaveAttribute("data-target", "true");
    expect(screen.getByText("C").closest("tr")).toHaveAttribute("data-target", "true");
    expect(screen.getByText("a").closest("tr")).not.toHaveAttribute("data-target");
    expect(screen.getAllByText("linked line")).toHaveLength(2);
    await user.click(screen.getByRole("button", { name: "New line 22" }));
    expect(onLineSelect).toHaveBeenLastCalledWith({ side: "new", number: 22 }, false);
    await user.keyboard("{Shift>}");
    await user.click(screen.getByRole("button", { name: "Old line 20" }));
    expect(onLineSelect).toHaveBeenLastCalledWith({ side: "old", number: 20 }, true);
  });

  it("shows gap counts, asks for full context once, and expands from it", async () => {
    const user = userEvent.setup();
    function Viewer() {
      const [context, setContext] = useState<string>();
      return <Diff path="a.ts" patch={twoHunks} contextPatch={context} onRequestContext={() => setContext(fullContext)} />;
    }
    render(<Viewer />);
    expect(screen.getByText("16 unchanged lines")).toBeInTheDocument();
    expect(screen.getByText("Unchanged lines below")).toBeInTheDocument();
    await user.click(screen.getAllByRole("button", { name: "Expand all 16" })[0] as HTMLElement);
    expect(screen.getByText("old 4")).toBeInTheDocument();
    expect(screen.getByText("old 19")).toBeInTheDocument();
    expect(screen.getByText("old 4").closest("tr")).toHaveTextContent("45");
    expect(screen.queryByText("16 unchanged lines")).toBeNull();
    // After the last hunk the length is known now: 8 lines, all revealed at once.
    expect(screen.getByText("8 unchanged lines")).toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "Expand all 8" }));
    expect(screen.getByText("old 30")).toBeInTheDocument();
  });

  it("reveals twenty lines at a time up and down a long gap", async () => {
    const user = userEvent.setup();
    const long = "@@ -1,2 +1,2 @@\n-a\n+A\n b\n@@ -60,2 +60,2 @@\n-y\n+Y\n z\n";
    const full = `@@ -1,61 +1,61 @@\n${Array.from({ length: 61 }, (_, i) => (i === 0 ? "-a\n+A" : i === 59 ? "-y\n+Y" : ` old ${i + 1}`)).join("\n")}\n`;
    render(<Diff path="a.ts" patch={long} contextPatch={full} onRequestContext={() => undefined} />);
    expect(screen.getByText("57 unchanged lines")).toBeInTheDocument();
    await user.click(screen.getAllByRole("button", { name: "Expand down" })[0] as HTMLElement);
    expect(screen.getByText("old 22")).toBeInTheDocument();
    expect(screen.queryByText("old 23")).toBeNull();
    await user.click(screen.getByRole("button", { name: "Expand up" }));
    expect(screen.getByText("old 40")).toBeInTheDocument();
    expect(screen.queryByText("old 39")).toBeNull();
    expect(screen.getByText("17 unchanged lines")).toBeInTheDocument();
  });

  it("steps between changes through its handle", () => {
    const ref = createRef<DiffHandle>();
    render(<Diff ref={ref} path="a.ts" patch={twoHunks} />);
    expect(ref.current?.changeCount).toBe(2);
    let moved = false;
    act(() => {
      moved = ref.current?.showChange(1) ?? false;
    });
    expect(moved).toBe(true);
    expect(screen.getByText("@@ -20,3 +21,3 @@").closest("td")).toHaveFocus();
    expect(screen.getByText("Change 2 of 2:", { exact: false })).toBeInTheDocument();
    expect(ref.current?.showChange(2)).toBe(false);
  });

  it("has no accessibility violations with every variant on", async () => {
    const { container } = render(
      <Diff
        path="a.ts"
        patch={twoHunks}
        scope="committed"
        wrap
        targetLines={{ side: "new", from: 2 }}
        onLineSelect={() => undefined}
        contextPatch={fullContext}
        onRequestContext={() => undefined}
        contextLoading
        actions={<button type="button">Copy path</button>}
      />,
    );
    await expectNoA11yViolations(container);
  });
});
