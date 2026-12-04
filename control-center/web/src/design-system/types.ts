/** The one state vocabulary: runs, units, gates, reviews, orders, devices. */
export type StateTone = "ok" | "wait" | "bad" | "idle";

/** A standing condition of the app. Something that went well is not one. */
export type BannerTone = Exclude<StateTone, "ok">;

/** Something that just happened. "In motion" is not an event. */
export type ToastTone = Exclude<StateTone, "wait">;

export type ButtonTone = "primary" | "secondary" | "danger" | "ghost";

export type ControlSize = "sm" | "md" | "lg";

/** A step on the 4 px space scale: --bf-space-1 … --bf-space-7. */
export type SpaceStep = 1 | 2 | 3 | 4 | 5 | 6 | 7;

/** The words that go with each tone when no better word is given. */
export const toneWords: Record<StateTone, string> = {
  ok: "done",
  wait: "in motion",
  bad: "failed",
  idle: "not started",
};
