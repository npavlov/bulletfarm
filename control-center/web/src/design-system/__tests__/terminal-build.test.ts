// @vitest-environment node
// (esbuild, which Vite builds with, refuses to run under jsdom.)
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { build, type Rollup } from "vite";

// The other terminal tests mock xterm.js, and the dev server never minifies,
// so neither sees what the production build does to the emulator. This test
// builds the module TerminalView loads lazily ("@xterm/xterm") with the
// project's own Vite configuration, loads the minified chunk and answers the
// mode query tmux sends on attach. A minifier that breaks xterm.js (bf-3qx.1.1:
// "ReferenceError: i is not defined" in requestMode) fails here.

const webRoot = resolve(__dirname, "../../..");

async function buildEmulatorChunk(): Promise<string> {
  const result = await build({
    configFile: resolve(webRoot, "vite.config.ts"),
    root: webRoot,
    logLevel: "silent",
    build: {
      write: false,
      emptyOutDir: false,
      copyPublicDir: false,
      rollupOptions: {
        input: { xterm: "@xterm/xterm" },
        // Keep the entry's exports: an app build would otherwise drop them.
        preserveEntrySignatures: "strict",
      },
    },
  });
  const outputs = (Array.isArray(result) ? result : [result]) as Rollup.RollupOutput[];
  const entry = outputs
    .flatMap((out) => out.output)
    .find((item): item is Rollup.OutputChunk => item.type === "chunk" && item.isEntry);
  if (!entry) throw new Error("the build produced no xterm chunk");
  return entry.code;
}

describe("the production build of the terminal emulator", () => {
  let dir = "";
  afterAll(() => {
    if (dir) rmSync(dir, { recursive: true, force: true });
  });

  it("answers tmux's mode query and keeps drawing", async () => {
    const code = await buildEmulatorChunk();
    dir = mkdtempSync(join(tmpdir(), "bf-xterm-build-"));
    const file = join(dir, "xterm.mjs");
    writeFileSync(file, code);
    const { Terminal } = (await import(/* @vite-ignore */ pathToFileURL(file).href)) as typeof import("@xterm/xterm");

    const term = new Terminal({ allowProposedApi: false });
    const replies: string[] = [];
    term.onData((data) => replies.push(data));
    // DECRQM for bracketed paste, as tmux sends it when a client attaches.
    term.write("\x1b[?2004$p");
    // A handler that throws stops the parser, so the next write never finishes.
    await new Promise<void>((done, fail) => {
      const timer = setTimeout(() => fail(new Error("xterm.js stopped drawing after the mode query")), 5_000);
      term.write("$ pwd\r\n", () => {
        clearTimeout(timer);
        done();
      });
    });

    expect(replies).toEqual(["\x1b[?2004;2$y"]);
    expect(term.buffer.active.getLine(0)?.translateToString(true)).toBe("$ pwd");
    term.dispose();
  }, 30_000);
});
