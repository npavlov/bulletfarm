/// <reference types="vitest/config" />
import { resolve } from "node:path";
import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

// The brand SVGs live at the repository root (brand/), outside this package.
const repoRoot = resolve(__dirname, "../..");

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
  },
  test: {
    environment: "jsdom",
    globals: true,
    setupFiles: ["./src/test/setup.ts"],
    css: { modules: { classNameStrategy: "non-scoped" } },
  },
});
