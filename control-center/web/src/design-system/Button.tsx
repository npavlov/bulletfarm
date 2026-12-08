import { forwardRef, type ButtonHTMLAttributes, type MouseEvent, type ReactNode } from "react";
import styles from "./Button.module.css";
import { linkTarget, runsScript } from "./internal";
import { LoaderDots } from "./Loader";
import { PixelIcon, type PixelIconName } from "./PixelIcon";
import type { ButtonTone, ControlSize } from "./types";
import { VisuallyHidden } from "./VisuallyHidden";

/** Native button attributes, minus the ones that would restyle it from outside. */
export type NativeButtonProps = Omit<ButtonHTMLAttributes<HTMLButtonElement>, "className" | "style" | "children">;

export interface ButtonProps extends NativeButtonProps {
  /** One `primary` per view. `danger` destroys work: confirm it with ConfirmDialog. */
  tone?: ButtonTone;
  size?: ControlSize;
  /** The action is running: shows a loader and blocks a second click. */
  loading?: boolean;
  /** A pixel icon before the label. */
  icon?: PixelIconName;
  /**
   * A call to action that navigates: "Open", "Open draft", "Review design".
   * Renders a link with the button's look. External URLs open a new tab, show ↗ and say so.
   * Disabled or loading, it renders as a disabled button.
   */
  href?: string;
  /** With `href`: force a new tab (true) or the same tab (false). Default: worked out from `href`. */
  external?: boolean;
  /** A verb that says what happens: "Approve plan". */
  children: ReactNode;
}

/** Starts an action, or, with `href`, goes somewhere while looking like one. */
export const Button = forwardRef<HTMLButtonElement, ButtonProps>(function Button(
  { tone = "secondary", size = "md", loading = false, icon, disabled, type = "button", href, external, children, ...rest },
  ref,
) {
  const lead = loading ? <LoaderDots /> : icon ? <PixelIcon name={icon} size="sm" color="inherit" /> : null;
  if (href !== undefined && !disabled && !loading && !runsScript(href)) {
    const { newTab } = linkTarget(href, external);
    const { onClick, id, "aria-label": ariaLabel, "aria-describedby": describedBy, "aria-current": current } = rest;
    return (
      <a
        href={href}
        id={id}
        className={styles.button}
        data-tone={tone}
        data-size={size}
        aria-label={ariaLabel}
        aria-describedby={describedBy}
        aria-current={current}
        target={newTab ? "_blank" : undefined}
        rel={newTab ? "noopener noreferrer" : undefined}
        onClick={onClick as unknown as ((event: MouseEvent<HTMLAnchorElement>) => void) | undefined}
      >
        {lead}
        <span>{children}</span>
        {newTab ? (
          <>
            <span aria-hidden="true">↗</span>
            <VisuallyHidden> (opens in a new tab)</VisuallyHidden>
          </>
        ) : null}
      </a>
    );
  }
  return (
    <button
      {...rest}
      ref={ref}
      type={type}
      className={styles.button}
      data-tone={tone}
      data-size={size}
      disabled={disabled || loading || href !== undefined && runsScript(href)}
      aria-busy={loading || undefined}
    >
      {lead}
      <span>{children}</span>
    </button>
  );
});
