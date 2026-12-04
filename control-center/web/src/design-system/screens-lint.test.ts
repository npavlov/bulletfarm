/*
 * The design-system guard in eslint.config.js, checked to fire: screens (files
 * outside design-system/) write no native controls, put no className or style
 * on design-system components, style nothing but layout, use no raw colours,
 * and import the design system from its index. Sample code only; nothing here
 * is a real screen.
 */
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { ESLint } from "eslint";
import { describe, expect, it } from "vitest";

const webRoot = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const eslint = new ESLint({ cwd: webRoot });

/** The guard's findings for CODE linted as if it lived at PATH (relative to web/). */
async function findings(code: string, path = "src/screens/Sample.tsx"): Promise<string[]> {
  const [result] = await eslint.lintText(code, { filePath: join(webRoot, path) });
  return (result?.messages ?? [])
    .filter((m) => m.ruleId === "no-restricted-syntax" || m.ruleId === "no-restricted-imports" || m.ruleId === "design-system/no-overrides")
    .map((m) => `${m.ruleId}: ${m.message}`);
}

const screen = (body: string, imports = 'import { Button, Panel, Stack } from "../design-system";') =>
  `${imports}\nexport function Sample() {\n  return (${body});\n}\n`;

describe("design-system guard (eslint)", () => {
  it("passes a screen made of design-system components", async () => {
    expect(
      await findings(screen('<Stack gap={2}><Panel title="RUNS"><Button tone="primary">Go</Button></Panel></Stack>')),
    ).toEqual([]);
  });

  it.each([
    ["button", "<button>Go</button>", "Button"],
    ["input", '<input aria-label="name" />', "TextField"],
    ["select", '<select aria-label="pick"><option>a</option></select>', "Select"],
    ["textarea", '<textarea aria-label="note" />', "multiline"],
    ["table", "<table><tbody><tr><td>1</td></tr></tbody></table>", "DataTable"],
    ["dialog", "<dialog open>Hi</dialog>", "Dialog"],
    ["a", '<a href="#/runs">Runs</a>', "Link"],
  ])("refuses a native <%s> in a screen", async (element, jsx, use) => {
    const found = await findings(screen(jsx));
    expect(found).toHaveLength(1);
    expect(found[0]).toContain(`native <${element}>`);
    expect(found[0]).toContain(use);
  });

  it("refuses className and style on design-system components", async () => {
    const found = await findings(screen('<Panel className="wide"><Button style={{ width: "100%" }}>Go</Button></Panel>'));
    expect(found).toEqual([
      expect.stringMatching(/design-system\/no-overrides: No `className` on the design-system component <Panel>/),
      expect.stringMatching(/design-system\/no-overrides: No `style` on the design-system component <Button>/),
    ]);
  });

  it("follows namespace and renamed imports", async () => {
    const code = screen(
      '<><DS.Panel className="x" /><Knob style={{}}>Go</Knob></>',
      'import * as DS from "../design-system";\nimport { Button as Knob } from "../design-system/index";',
    );
    expect(await findings(code)).toEqual([
      expect.stringContaining("<DS.Panel>"),
      expect.stringContaining("<Knob>"),
    ]);
  });

  it("leaves className and style alone on a screen's own elements and components", async () => {
    const code = screen(
      '<div className="layout" style={{ display: "grid", gap: "var(--bf-space-3)" }}><Card className="x" /></div>',
      'import { Card } from "./Card";',
    );
    expect(await findings(code)).toEqual([]);
  });

  it("refuses colour, type, border and shadow in a screen's inline style", async () => {
    const found = await findings(screen('<div style={{ color: "var(--bf-text)", fontSize: 12, boxShadow: "none" }} />'));
    expect(found).toHaveLength(3);
    expect(found[0]).toContain("layout only");
  });

  it("refuses raw colours and raw tokens", async () => {
    const found = await findings(
      'export const a = "#ff8800";\nexport const b = "rgb(1, 2, 3)";\nexport const c = "var(--bf-raw-brass)";\nexport const d = `oklch(${1} 0 0)`;\n',
      "src/screens/colours.ts",
    );
    expect(found).toHaveLength(4);
    expect(found.every((f) => f.includes("rule 5"))).toBe(true);
    expect(await findings('export const route = "#/showcase";\n', "src/screens/routes.ts")).toEqual([]);
  });

  it("refuses deep imports into the design system", async () => {
    const found = await findings('import { Button } from "../design-system/Button";\nexport { Button };\n');
    expect(found).toEqual([expect.stringContaining("from its index")]);
    expect(await findings('import { Button } from "../design-system/index";\nexport { Button };\n')).toEqual([]);
    expect(await findings('import { setUpDesignSystem } from "./design-system/setup";\nexport { setUpDesignSystem };\n', "src/main.tsx")).toEqual([]);
  });

  it("does not apply inside the design system or to tests", async () => {
    expect(await findings("export const B = () => <button type=\"button\">Go</button>;\n", "src/design-system/Sample.tsx")).toEqual([]);
    expect(await findings("export const B = () => <button type=\"button\">Go</button>;\n", "src/screens/Sample.test.tsx")).toEqual([]);
  });
}, 60_000);
