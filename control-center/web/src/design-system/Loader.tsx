import styles from "./Loader.module.css";
import { VisuallyHidden } from "./VisuallyHidden";

/** Three pixels blinking in steps. Decorative; used inside Button too. */
export function LoaderDots() {
  return (
    <span className={styles.dots} aria-hidden="true">
      <span className={styles.dot} />
      <span className={styles.dot} />
      <span className={styles.dot} />
    </span>
  );
}

export interface LoaderProps {
  /** What is loading, in words: "Loading runs". Read out; shown in the block variant. */
  label: string;
  /** `inline` sits in a line of text; `block` fills the place the content will appear. */
  variant?: "inline" | "block";
}

/** Something is on its way. Stepped, and still when reduced motion is asked for. */
export function Loader({ label, variant = "inline" }: LoaderProps) {
  if (variant === "block") {
    return (
      <div className={styles.block} role="status">
        <LoaderDots />
        <span>{label}</span>
      </div>
    );
  }
  return (
    <span className={styles.inline} role="status">
      <LoaderDots />
      <VisuallyHidden>{label}</VisuallyHidden>
    </span>
  );
}
