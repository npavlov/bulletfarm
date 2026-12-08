import { afterEach, describe, expect, it } from "vitest";
import {
  changesHash, formatLine, listSignature, matchesPath, matchesStatus, parseChangesQuery, parseLine, readViewed,
  shortHash, storeViewed, viewedRunLimit, viewedState, type Change,
} from "./changesView";

const file: Change = { path: "src/claims/handler.go", oldPath: "", status: "modified", binary: false, added: 3, removed: 1, scope: "uncommitted" };

afterEach(() => window.localStorage.clear());

describe("the changes URL", () => {
  it("reads and writes the file, line and filters in the hash query", () => {
    const query = parseChangesQuery("#/runs/demo/changes?file=src%2Fa.go&line=R42-R50&q=*.go&status=uncommitted&viewed=hide");
    expect(query).toEqual({ file: "src/a.go", line: { side: "new", from: 42, to: 50 }, q: "*.go", status: "uncommitted", hideViewed: true });
    expect(changesHash("demo", query)).toBe("#/runs/demo/changes?file=src%2Fa.go&line=R42-R50&q=*.go&status=uncommitted&viewed=hide");
    expect(changesHash("demo", { q: "", status: "any", hideViewed: false })).toBe("#/runs/demo/changes");
    expect(parseChangesQuery("#/runs/demo/changes?status=bogus").status).toBe("any");
  });

  it("parses one line or a range on either side", () => {
    expect(parseLine("L7")).toEqual({ side: "old", from: 7, to: undefined });
    expect(parseLine("R3-5")).toEqual({ side: "new", from: 3, to: 5 });
    expect(parseLine("R3-R3")).toEqual({ side: "new", from: 3, to: undefined });
    expect(parseLine("X1")).toBeUndefined();
    expect(formatLine({ side: "old", from: 7, to: 9 })).toBe("L7-L9");
  });
});

describe("filters", () => {
  it("matches plain text anywhere and globs against the path or the file name", () => {
    expect(matchesPath("", "a/b.go")).toBe(true);
    expect(matchesPath("CLAIMS", "src/claims/handler.go")).toBe(true);
    expect(matchesPath("*.go", "src/claims/handler.go")).toBe(true);
    expect(matchesPath("*.go", "src/claims/handler.ts")).toBe(false);
    expect(matchesPath("web/**", "web/src/App.tsx")).toBe(true);
    expect(matchesPath("web/*", "web/src/App.tsx")).toBe(false);
    expect(matchesPath("src/*/handler.go", "src/claims/handler.go")).toBe(true);
    expect(matchesPath("handler.g?", "src/claims/handler.go")).toBe(true);
    expect(matchesPath("(a)*", "(a)b")).toBe(true);
  });

  it("filters by status, binary and not committed", () => {
    expect(matchesStatus("any", file)).toBe(true);
    expect(matchesStatus("modified", file)).toBe(true);
    expect(matchesStatus("added", file)).toBe(false);
    expect(matchesStatus("uncommitted", file)).toBe(true);
    expect(matchesStatus("uncommitted", { ...file, scope: "committed" })).toBe(false);
    expect(matchesStatus("binary", { ...file, binary: true })).toBe(true);
  });
});

describe("viewed marks", () => {
  it("tells viewed from changed since viewed by the list signature and the patch hash", () => {
    const mark = { s: listSignature(file), p: shortHash("+a\n") };
    expect(viewedState(undefined, file)).toBe("none");
    expect(viewedState(mark, file)).toBe("viewed");
    expect(viewedState(mark, file, "+a\n")).toBe("viewed");
    expect(viewedState(mark, file, "+b\n")).toBe("changed");
    expect(viewedState(mark, { ...file, added: 4 })).toBe("changed");
    expect(shortHash("x")).toMatch(/^[0-9a-f]{8}$/);
  });

  it("stores marks per run and keeps only the most recent runs", () => {
    storeViewed("run-0", { "a.go": { s: "1" } });
    expect(readViewed("run-0")).toEqual({ "a.go": { s: "1" } });
    for (let i = 1; i <= viewedRunLimit; i++) storeViewed(`run-${i}`, { "a.go": { s: String(i) } });
    expect(readViewed("run-0")).toEqual({});
    expect(readViewed(`run-${viewedRunLimit}`)).toEqual({ "a.go": { s: String(viewedRunLimit) } });
    window.localStorage.setItem("bulletfarm.changes-viewed.broken", "{not json");
    expect(readViewed("broken")).toEqual({});
  });
});
