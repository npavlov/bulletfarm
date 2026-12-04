import { useEffect, type MouseEvent, type ReactNode } from "react";
import styles from "./Link.module.css";
import { VisuallyHidden } from "./VisuallyHidden";

export type LinkVariant = "inline" | "standalone";

export interface LinkProps {
  /** Where it goes. A `javascript:`, `vbscript:` or `data:` URL is refused: the label is shown as plain text. */
  href: string;
  /** Says where it goes: "Open pull request", "the plan". */
  children: ReactNode;
  /**
   * `inline` (default) sits in running text and is underlined. `standalone` is a
   * link on its own line, such as "Open pull request"; it is a full tap target on phones.
   */
  variant?: LinkVariant;
  /**
   * Opens in a new tab and shows the host after the label. Left out, it is
   * worked out from `href`: an absolute http(s) URL on another origin is external.
   */
  external?: boolean;
  /** For in-app navigation: call `event.preventDefault()` and route. */
  onClick?: (event: MouseEvent<HTMLAnchorElement>) => void;
}

/** True for a URL that would run script. Browsers ignore whitespace and control characters in the scheme. */
function runsScript(href: string): boolean {
  const compact = Array.from(href)
    .filter((char) => char.charCodeAt(0) > 0x20)
    .join("")
    .toLowerCase();
  return /^(?:javascript|vbscript|data):/.test(compact);
}

/** The parsed URL when `href` is absolute http(s) (or protocol-relative); null otherwise. */
function absoluteUrl(href: string): URL | null {
  if (!/^\s*(https?:)?\/\//i.test(href)) return null;
  try {
    return new URL(href.trim(), typeof window === "undefined" ? undefined : window.location.href);
  } catch {
    return null;
  }
}

function currentOrigin(): string | null {
  return typeof window === "undefined" ? null : window.location.origin;
}

/** Goes somewhere. In running text, or on its own. External links open in a new tab and say where they go. */
export function Link({ href, children, variant = "inline", external, onClick }: LinkProps) {
  const refused = runsScript(href);

  useEffect(() => {
    if (refused && import.meta.env.DEV) {
      console.error(`Link refused a script or data URL; showing its label as text. href: ${href}`);
    }
  }, [refused, href]);

  if (refused) {
    return (
      <span className={styles.refused} data-variant={variant}>
        {children}
      </span>
    );
  }

  const url = absoluteUrl(href);
  const newTab = external ?? (url !== null && url.origin !== currentOrigin());
  const host = newTab && url ? url.host : null;

  return (
    <a
      href={href}
      className={styles.link}
      data-variant={variant}
      data-external={newTab || undefined}
      target={newTab ? "_blank" : undefined}
      rel={newTab ? "noopener noreferrer" : undefined}
      onClick={onClick}
    >
      {children}
      {host ? (
        <>
          {" "}
          <span className={styles.host}>
            {host}
            <span aria-hidden="true"> ↗</span>
          </span>
        </>
      ) : null}
      {newTab ? <VisuallyHidden> (opens in a new tab)</VisuallyHidden> : null}
    </a>
  );
}
