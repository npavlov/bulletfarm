import { forwardRef } from "react";
import type { NativeButtonProps } from "./Button";
import styles from "./Button.module.css";
import { LoaderDots } from "./Loader";
import { PixelIcon, type PixelIconName } from "./PixelIcon";
import type { ButtonTone, ControlSize } from "./types";

export interface IconButtonProps extends Omit<NativeButtonProps, "aria-label" | "title"> {
  /** What the button does, in words. Required: it is the button's only name. */
  label: string;
  icon: PixelIconName;
  tone?: ButtonTone;
  size?: ControlSize;
  loading?: boolean;
}

/** A square button with a pixel icon and an accessible label. */
export const IconButton = forwardRef<HTMLButtonElement, IconButtonProps>(function IconButton(
  { label, icon, tone = "secondary", size = "md", loading = false, disabled, type = "button", ...rest },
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
      data-shape="square"
      aria-label={label}
      title={label}
      disabled={disabled || loading}
      aria-busy={loading || undefined}
    >
      {loading ? <LoaderDots /> : <PixelIcon name={icon} size={size === "lg" ? "md" : "sm"} color="inherit" />}
    </button>
  );
});
