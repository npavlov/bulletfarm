import { logoArt } from "./brand";
import styles from "./Logo.module.css";

export type LogoVariant = "mark" | "lockup" | "favicon";

export interface LogoProps {
  /** `mark` 32 px, `lockup` 108 px wide, `favicon` 16 px — before scaling. Use `favicon` under 32 px. */
  variant?: LogoVariant;
  /** Whole numbers only: pixel art is never smoothed. */
  scale?: 1 | 2 | 3 | 4 | 6 | 8;
  /** Set when the product name is already written next to the logo. */
  decorative?: boolean;
}

/** The Bullet Farm mark, lockup or favicon, drawn from brand/. Never redrawn or recoloured. */
export function Logo({ variant = "mark", scale = 1, decorative = false }: LogoProps) {
  const art = logoArt[variant];
  return (
    <svg
      className={styles.logo}
      data-variant={variant}
      width={art.width * scale}
      height={art.height * scale}
      viewBox={`0 0 ${art.width} ${art.height}`}
      shapeRendering="crispEdges"
      role={decorative ? undefined : "img"}
      aria-label={decorative ? undefined : "Bullet Farm"}
      aria-hidden={decorative ? true : undefined}
      focusable="false"
    >
      {art.layers.map((layer, i) => (
        <path key={i} d={layer.d} fill={layer.fill ?? "currentColor"} />
      ))}
    </svg>
  );
}
