import "@testing-library/jest-dom/vitest";
import { cleanup } from "@testing-library/react";
import { afterEach, vi } from "vitest";
import { resetEventsForTests } from "../api/events";
import { resetResourcesForTests } from "../api/resource";

// A few tests run in plain Node (`@vitest-environment node`), without a DOM.
const hasDom = typeof window !== "undefined";

// Node 25 ships its own global localStorage, which shadows jsdom's and has no
// methods unless Node is given a storage file. Tests get an in-memory one.
if (hasDom && typeof window.localStorage?.getItem !== "function") {
  class MemoryStorage implements Storage {
    #items = new Map<string, string>();
    get length() {
      return this.#items.size;
    }
    clear() {
      this.#items.clear();
    }
    getItem(key: string) {
      return this.#items.get(key) ?? null;
    }
    key(index: number) {
      return [...this.#items.keys()][index] ?? null;
    }
    removeItem(key: string) {
      this.#items.delete(key);
    }
    setItem(key: string, value: string) {
      this.#items.set(key, String(value));
    }
  }
  Object.defineProperty(globalThis, "Storage", { configurable: true, writable: true, value: MemoryStorage });
  Object.defineProperty(window, "localStorage", { configurable: true, value: new MemoryStorage() });
}

afterEach(() => {
  if (!hasDom) return;
  cleanup();
  resetResourcesForTests();
  resetEventsForTests();
  document.documentElement.removeAttribute("data-theme");
  try {
    window.localStorage.clear();
  } catch {
    // ignore
  }
});

// jsdom has no matchMedia. Default: the system prefers dark.
if (hasDom && typeof window.matchMedia !== "function") {
  Object.defineProperty(window, "matchMedia", {
    writable: true,
    configurable: true,
    value: vi.fn((query: string) => ({
      matches: false,
      media: query,
      onchange: null,
      addEventListener: vi.fn(),
      removeEventListener: vi.fn(),
      addListener: vi.fn(),
      removeListener: vi.fn(),
      dispatchEvent: vi.fn(),
    })),
  });
}

// jsdom implements <dialog> without showModal/close.
if (typeof HTMLDialogElement !== "undefined") {
  const proto = HTMLDialogElement.prototype;
  if (typeof proto.showModal !== "function") {
    proto.showModal = function showModal(this: HTMLDialogElement) {
      this.setAttribute("open", "");
    };
  }
  if (typeof proto.close !== "function") {
    proto.close = function close(this: HTMLDialogElement) {
      this.removeAttribute("open");
      this.dispatchEvent(new Event("close"));
    };
  }
}
