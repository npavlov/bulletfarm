import { useEffect, useId, useRef, useState, type FocusEvent, type KeyboardEvent } from "react";
import { IconButton } from "./IconButton";
import styles from "./Menu.module.css";
import { PixelIcon, type PixelIconName } from "./PixelIcon";
import type { ControlSize } from "./types";

export interface MenuItem {
  /** Stable key for the item. */
  id: string;
  /** A verb that says what happens: "Retry gate". A danger item says it too: "Abort run". */
  label: string;
  /** Runs after the menu has closed and focus is back on its button. */
  onSelect: () => void;
  /** `danger` for an action that destroys work. Its label must still say so in words. */
  tone?: "danger";
  /** Shown but cannot be chosen; the arrow keys skip it. */
  disabled?: boolean;
  /** A pixel icon before the label. */
  icon?: PixelIconName;
}

/** The trigger is quiet: a menu is never the primary action. */
export type MenuTriggerTone = "secondary" | "ghost";

export interface MenuProps {
  /** The button's accessible name, and the menu's: "Actions for run 0413". */
  label: string;
  items: readonly MenuItem[];
  /** The trigger's size. */
  size?: ControlSize;
  /** The trigger's tone. Default `ghost`. */
  tone?: MenuTriggerTone;
  /** Disables the trigger. */
  disabled?: boolean;
}

type Edge = "first" | "last";

/** Actions behind a "more" button. Opens under the button, aligned to its right edge. */
export function Menu({ label, items, size = "md", tone = "ghost", disabled = false }: MenuProps) {
  const [open, setOpen] = useState(false);
  const wrapRef = useRef<HTMLDivElement>(null);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);
  // Where focus goes once the menu has rendered.
  const pendingFocus = useRef<Edge | null>(null);
  // Set while a Tab keypress is moving focus out of the menu.
  const tabbing = useRef(false);
  const triggerId = useId();
  const menuId = useId();

  function enabledItems(): HTMLButtonElement[] {
    const menu = menuRef.current;
    return menu ? Array.from(menu.querySelectorAll<HTMLButtonElement>('[role="menuitem"]:not(:disabled)')) : [];
  }

  function focusEdge(edge: Edge) {
    const list = enabledItems();
    // With nothing to choose, focus rests on the menu itself so Escape still works.
    const target = edge === "first" ? list[0] : list[list.length - 1];
    (target ?? menuRef.current)?.focus();
  }

  function openAt(edge: Edge) {
    if (open) {
      focusEdge(edge);
      return;
    }
    pendingFocus.current = edge;
    setOpen(true);
  }

  function close(returnFocus: boolean) {
    setOpen(false);
    if (returnFocus) triggerRef.current?.focus();
  }

  useEffect(() => {
    if (!open || !pendingFocus.current) return;
    focusEdge(pendingFocus.current);
    pendingFocus.current = null;
  });

  // A click or tap anywhere outside closes it.
  useEffect(() => {
    if (!open) return;
    function onPointerDown(event: Event) {
      if (event.target instanceof Node && wrapRef.current?.contains(event.target)) return;
      setOpen(false);
    }
    document.addEventListener("pointerdown", onPointerDown);
    return () => document.removeEventListener("pointerdown", onPointerDown);
  }, [open]);

  function onTriggerKeyDown(event: KeyboardEvent<HTMLButtonElement>) {
    // Enter and Space reach onClick as a native click.
    if (event.key === "ArrowDown") {
      event.preventDefault();
      openAt("first");
    } else if (event.key === "ArrowUp") {
      event.preventDefault();
      openAt("last");
    }
  }

  function onMenuKeyDown(event: KeyboardEvent<HTMLDivElement>) {
    const list = enabledItems();
    const index = list.findIndex((item) => item === document.activeElement);
    let next: number | null = null;
    switch (event.key) {
      case "ArrowDown":
        next = (index + 1) % list.length;
        break;
      case "ArrowUp":
        next = index <= 0 ? list.length - 1 : index - 1;
        break;
      case "Home":
        next = 0;
        break;
      case "End":
        next = list.length - 1;
        break;
      case "Escape":
        event.preventDefault();
        close(true);
        return;
      case "Tab":
        if (event.shiftKey) {
          // The button is the previous stop anyway.
          event.preventDefault();
          close(true);
        } else {
          // The browser moves focus on from the item; the blur that follows closes the menu.
          tabbing.current = true;
        }
        return;
      default:
        return;
    }
    event.preventDefault();
    if (list.length > 0) list[next]?.focus();
  }

  function onBlur(event: FocusEvent<HTMLDivElement>) {
    // Focus moved to something else on the page, or out of it by Tab. A null target
    // otherwise is a click, which the pointer handler decides on.
    const to = event.relatedTarget;
    const leftByTab = tabbing.current;
    tabbing.current = false;
    if (!open) return;
    if (to instanceof Node ? !wrapRef.current?.contains(to) : leftByTab) setOpen(false);
  }

  function select(item: MenuItem) {
    if (item.disabled) return;
    close(true);
    item.onSelect();
  }

  return (
    <div ref={wrapRef} className={styles.menu} onBlur={onBlur}>
      <IconButton
        ref={triggerRef}
        id={triggerId}
        label={label}
        icon="more"
        tone={tone}
        size={size}
        disabled={disabled}
        aria-haspopup="menu"
        aria-expanded={open}
        aria-controls={open ? menuId : undefined}
        onClick={() => (open ? close(false) : openAt("first"))}
        onKeyDown={onTriggerKeyDown}
      />
      {open ? (
        <div
          ref={menuRef}
          id={menuId}
          role="menu"
          aria-labelledby={triggerId}
          tabIndex={-1}
          className={styles.popup}
          onKeyDown={onMenuKeyDown}
        >
          {items.map((item) => (
            <button
              key={item.id}
              type="button"
              role="menuitem"
              tabIndex={-1}
              disabled={item.disabled}
              data-tone={item.tone}
              className={styles.item}
              onClick={() => select(item)}
            >
              {item.icon ? <PixelIcon name={item.icon} size="sm" color="inherit" /> : null}
              <span className={styles.label}>{item.label}</span>
            </button>
          ))}
        </div>
      ) : null}
    </div>
  );
}
