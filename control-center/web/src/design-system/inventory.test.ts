/*
 * The inventory in README.md is the design system's table of contents. This
 * test keeps it honest against the code:
 *   - a row marked done names components that index.ts exports and that the
 *     showcase has a specimen for (a specimen title may name several: "Stack, Row, Grid");
 *   - a row marked planned names nothing that is exported yet;
 *   - every component index.ts exports has a row, or is named in a row's notes
 *     as a companion (`ToastProvider` in the `Toast` row);
 *   - every specimen is for a component in the inventory;
 *   - every component file here is exported from index.ts, or is internal.
 */
import { readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import * as designSystem from "./index";
import { specimens } from "./showcase/specimens";

const here = dirname(fileURLToPath(import.meta.url));

/** Component files that are building blocks of other components, never exported. */
const internalComponents = new Set(["VisuallyHidden"]);

interface Row {
  names: string[];
  notes: string;
  status: string;
  line: number;
}

function inventoryRows(): Row[] {
  const lines = readFileSync(join(here, "README.md"), "utf8").split("\n");
  const start = lines.findIndex((line) => /^## Inventory\s*$/.test(line));
  expect(start, "README.md has an ## Inventory section").toBeGreaterThanOrEqual(0);
  const rows: Row[] = [];
  for (let i = start + 1; i < lines.length && !/^## /.test(lines[i] ?? ""); i++) {
    const line = lines[i] ?? "";
    if (!line.startsWith("| `")) continue; // headers, separators, prose
    const cells = line.split("|").slice(1, -1).map((cell) => cell.trim());
    const names = [...(cells[0] ?? "").matchAll(/`([A-Za-z]+)`/g)].map((m) => m[1] ?? "");
    rows.push({ names, notes: cells.slice(1, -1).join(" | "), status: cells.at(-1) ?? "", line: i + 1 });
  }
  return rows;
}

const rows = inventoryRows();
const rowNames = new Set(rows.flatMap((row) => row.names));
const doneNames = rows.filter((row) => row.status === "done").flatMap((row) => row.names);
const plannedNames = rows.filter((row) => row.status === "planned").flatMap((row) => row.names);

/** Runtime exports named like components (types vanish at runtime). */
const exported = new Set(
  Object.entries(designSystem)
    .filter(([name, value]) => /^[A-Z]/.test(name) && (typeof value === "function" || typeof value === "object"))
    .map(([name]) => name),
);

const specimenNames = specimens.flatMap((specimen) => specimen.name.split(",").map((name) => name.trim()));

describe("design system inventory", () => {
  it("reads the inventory", () => {
    expect(rows.length).toBeGreaterThan(20);
  });

  it("marks every row done or planned", () => {
    const bad = rows.filter((row) => row.status !== "done" && row.status !== "planned");
    expect(bad.map((row) => `README.md:${row.line}: status "${row.status}"`)).toEqual([]);
  });

  it("exports every component a row says is done", () => {
    expect(doneNames.filter((name) => !exported.has(name))).toEqual([]);
  });

  it("shows every component a row says is done in the showcase", () => {
    expect(doneNames.filter((name) => !specimenNames.includes(name))).toEqual([]);
  });

  it("exports nothing a row still calls planned (mark it done)", () => {
    expect(plannedNames.filter((name) => exported.has(name))).toEqual([]);
  });

  it("has a row for every exported component", () => {
    const companions = new Set(rows.flatMap((row) => [...row.notes.matchAll(/`([A-Z][A-Za-z]*)`/g)].map((m) => m[1])));
    const missing = [...exported].filter((name) => !rowNames.has(name) && !companions.has(name));
    expect(missing).toEqual([]);
  });

  it("has a specimen only for components in the inventory", () => {
    expect(specimenNames.filter((name) => !rowNames.has(name))).toEqual([]);
  });

  it("exports every component file, unless it is internal", () => {
    const files = readdirSync(here)
      .filter((file) => /^[A-Z][A-Za-z]*\.tsx$/.test(file))
      .map((file) => file.replace(/\.tsx$/, ""));
    expect(files.filter((name) => !exported.has(name) && !internalComponents.has(name))).toEqual([]);
    expect([...internalComponents].filter((name) => !files.includes(name))).toEqual([]);
  });
});
