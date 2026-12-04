import { forwardRef, type ButtonHTMLAttributes, type ReactNode } from "react";
import styles from "./Button.module.css";
import { LoaderDots } from "./Loader";
import { PixelIcon, type PixelIconName } from "./PixelIcon";
import type { ButtonTone, ControlSize } from "./types";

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
  /** A verb that says what happens: "Approve plan". */
  children: ReactNode;
}

/** Starts an action. */
export const Button = forwardRef<HTMLButtonElement, ButtonProps>(function Button(
  { tone = "secondary", size = "md", loading = false, icon, disabled, type = "button", children, ...rest },
  ref,
) {
  return (
    <button
      {...rest}
      ref={ref}
      type={type}
      className={styles.button}
      data-tone={tone}
      data-size={size}
      disabled={disabled || loading}
      aria-busy={loading || undefined}
    >
      {loading ? <LoaderDots /> : icon ? <PixelIcon name={icon} size="sm" color="inherit" /> : null}
      <span>{children}</span>
    </button>
  );
});
