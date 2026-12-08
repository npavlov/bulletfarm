/*
 * The document title belongs to the App, which names each route. A view that
 * learns more than its route says (a run that does not exist) replaces the
 * title while it is on screen.
 */
import { createContext, useContext, useEffect, useRef } from "react";

export const PageTitleSlot = createContext<((title: string | undefined) => void) | null>(null);

/** While `title` is set, the document title names it instead of the route's own title. */
export function usePageTitle(title: string | undefined) {
  const set = useContext(PageTitleSlot);
  useEffect(() => {
    set?.(title);
  }, [set, title]);
  useEffect(() => () => set?.(undefined), [set]);
}

/**
 * Calls `close` when `view` changes: Back, Forward, a tab or a typed address
 * moved to another view, so a dialog opened over the old one goes with it.
 */
export function useCloseOnViewChange(view: string, close: () => void) {
  const shown = useRef(view);
  const latest = useRef(close);
  latest.current = close;
  useEffect(() => {
    if (shown.current === view) return;
    shown.current = view;
    latest.current();
  }, [view]);
}
