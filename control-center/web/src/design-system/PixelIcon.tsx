import { iconArt } from "./brand";
import styles from "./PixelIcon.module.css";

export type PixelIconName = keyof typeof iconArt;
export type PixelIconSize = "sm" | "md" | "lg";

/** Every icon in the set, in drawing order. */
export const pixelIconNames = Object.keys(iconArt) as PixelIconName[];

const trackIcons: readonly PixelIconName[] = ["architect", "witness", "guzzoline"];

export interface PixelIconProps {
  name: PixelIconName;
  /** 16, 24 or 32 px: whole multiples of the 8 px grid. */
  size?: PixelIconSize;
  /** Gives the icon a name for assistive technology. Without it, the icon is decorative. */
  label?: string;
  /**
   * "brand" (default) colours the track icons (Architect, Code Review, Guzzoline)
   * from their tokens; "inherit" takes the surrounding text colour. Interface
   * icons always inherit.
   */
  color?: "brand" | "inherit";
}

/** A named 8 × 8 pixel icon from brand/, coloured from tokens. */
export function PixelIcon({ name, size = "md", label, color = "brand" }: PixelIconProps) {
  const art = iconArt[name];
  const branded = color === "brand" && trackIcons.includes(name);
  return (
    <svg
      className={styles.icon}
      data-size={size}
      data-color={branded ? name : undefined}
      viewBox={`0 0 ${art.width} ${art.height}`}
      shapeRendering="crispEdges"
      role={label ? "img" : undefined}
      aria-label={label}
      aria-hidden={label ? undefined : true}
      focusable="false"
    >
      {art.layers.map((layer, i) => (
        <path key={i} d={layer.d} fill="currentColor" />
      ))}
    </svg>
  );
}
