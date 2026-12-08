/// <reference types="vitest/config" />
import { resolve } from "node:path";
import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

// The brand SVGs live at the repository root (brand/), outside this package.
const repoRoot = resolve(__dirname, "../..");

/**
 * Browsers that run ES2022 natively, so the build never lowers newer syntax.
 * Vite 6's default ("es2020") makes esbuild rewrite `a ||= b`; combined with
 * minification, esbuild 0.25 drops the declaration of an unused `let` and
 * leaves `void 0 || (x = {})`, an assignment to an undeclared name. xterm.js
 * 6 has exactly that in its DECRQM handler, so the production terminal threw
 * "ReferenceError: i is not defined" on tmux's first mode query and drew
 * nothing (bf-3qx.1.1). Same floor as tsconfig's target; checked by
 * src/design-system/__tests__/terminal-build.test.ts.
 */
const buildTarget = ["es2022", "chrome107", "edge107", "firefox104", "safari16"];

export default defineConfig({
  plugins: [react()],
  // Relative asset URLs: the Go service embeds dist/ and may serve it under any path.
  base: "./",
  server: {
    fs: { allow: [repoRoot] },
  },
  build: {
    outDir: "dist",
    emptyOutDir: true,
    target: buildTarget,
  },
  test: {
    environment: "jsdom",
    globals: true,
    setupFiles: ["./src/test/setup.ts"],
    css: { modules: { classNameStrategy: "non-scoped" } },
  },
});
