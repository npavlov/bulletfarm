import { useEffect, useId, useMemo, useRef, useState } from "react";
import { Button } from "./Button";
import { Mono } from "./Mono";
import styles from "./PairDevice.module.css";
import { Pill } from "./Pill";
import { VisuallyHidden } from "./VisuallyHidden";

export interface PairDeviceProps {
  /** The QR matrix, row by row; true is a dark module. The server encodes it; this only draws it. */
  modules: readonly (readonly boolean[])[];
  /** The pairing link the QR code carries. Shown with a copy button. */
  link: string;
  /** The one-time code, for typing by hand. Grouped for reading: "K7Q49X" shows as "K7Q-49X". */
  code: string;
  /** When the code stops working, in epoch milliseconds. */
  expiresAt: number;
  /** The clock, in epoch milliseconds. Default Date.now; tests inject their own. */
  now?: () => number;
  /** Makes a new code. Without it, an expired code offers no way on. */
  onRenew?: () => void;
  /** A new code is being made. */
  renewing?: boolean;
}

/** Modules of light margin around the code, as the QR standard asks. */
const QUIET_ZONE = 4;
/** The drawn size the scale aims at, in CSS pixels. Each module is a whole number of pixels. */
const QR_TARGET_SIZE = 200;
/** Below this many seconds left, the countdown takes the wait tone. */
const URGENT_SECONDS = 60;

/** "K7Q49X" → "K7Q-49X". A code that already has separators is shown as given. */
function groupCode(code: string): string {
  if (/[\s-]/.test(code)) return code;
  const size = code.length % 4 === 0 && code.length % 3 !== 0 ? 4 : 3;
  if (code.length <= size + 1) return code;
  return (code.match(new RegExp(`.{1,${size}}`, "g")) ?? [code]).join("-");
}

/** 272 → "4:32". */
function formatClock(seconds: number): string {
  const s = seconds % 60;
  return `${Math.floor(seconds / 60)}:${s < 10 ? "0" : ""}${s}`;
}

/** One path for every dark module, run by run along each row, offset by the quiet zone. */
function modulePath(modules: readonly (readonly boolean[])[]): string {
  const parts: string[] = [];
  modules.forEach((row, y) => {
    let x = 0;
    while (x < row.length) {
      if (!row[x]) {
        x += 1;
        continue;
      }
      let end = x;
      while (end < row.length && row[end]) end += 1;
      parts.push(`M${x + QUIET_ZONE} ${y + QUIET_ZONE}h${end - x}v1h${x - end}z`);
      x = end;
    }
  });
  return parts.join("");
}

/** A QR code drawn as crisp square modules, dark on light in both themes. */
function QrCode({ modules }: { modules: readonly (readonly boolean[])[] }) {
  const columns = modules.reduce((max, row) => Math.max(max, row.length), 0);
  const width = columns + QUIET_ZONE * 2;
  const height = modules.length + QUIET_ZONE * 2;
  const scale = Math.max(1, Math.floor(QR_TARGET_SIZE / Math.max(width, height)));
  const d = useMemo(() => modulePath(modules), [modules]);
  return (
    <svg
      className={styles.qrCode}
      role="img"
      aria-label="QR code for the pairing link"
      viewBox={`0 0 ${width} ${height}`}
      width={width * scale}
      height={height * scale}
      shapeRendering="crispEdges"
      focusable="false"
    >
      <rect className={styles.qrLight} width={width} height={height} />
      <path className={styles.qrDark} d={d} />
    </svg>
  );
}

/** Pairs a phone or another computer: a QR code, the link with copy, and the one-time code counting down. */
export function PairDevice({ modules, link, code, expiresAt, now, onRenew, renewing = false }: PairDeviceProps) {
  const clock = useRef(now ?? Date.now);
  clock.current = now ?? Date.now;
  const [current, setCurrent] = useState(() => clock.current());
  const titleId = useId();

  const seconds = Math.max(0, Math.ceil((expiresAt - current) / 1000));
  const expired = seconds === 0;
  const urgent = !expired && seconds < URGENT_SECONDS;

  useEffect(() => {
    if (expired) return;
    const tick = () => setCurrent(clock.current());
    tick();
    const interval = setInterval(tick, 1000);
    return () => clearInterval(interval);
  }, [expired, expiresAt]);

  return (
    <section className={styles.pair} aria-labelledby={titleId}>
      <h3 id={titleId} className={styles.title}>
        Pair a device
      </h3>
      <p className={styles.hint}>
        Scan with the phone&apos;s camera, or open the link on the other device. The code works once.
      </p>

      {expired ? (
        <div className={styles.expired}>
          <Pill tone="idle">expired</Pill>
          <p className={styles.expiredText}>This code has expired and pairs nothing now. Make a new one to go on.</p>
          {onRenew ? (
            <Button tone="primary" loading={renewing} onClick={onRenew}>
              New code
            </Button>
          ) : null}
        </div>
      ) : (
        <div className={styles.live}>
          <div className={styles.qr}>
            <QrCode modules={modules} />
          </div>
          <div className={styles.side}>
            <dl className={styles.codeBox}>
              <dt className={styles.codeLabel}>One-time code</dt>
              <dd className={styles.code}>{groupCode(code)}</dd>
            </dl>
            <div className={styles.timerRow}>
              <p className={styles.timer} role="timer" aria-live="off" data-urgent={urgent || undefined}>
                Expires in {formatClock(seconds)}
              </p>
              {urgent ? <Pill tone="wait">expires soon</Pill> : null}
            </div>
          </div>
          <div className={styles.link}>
            <Mono variant="block" label="Pairing link">
              {link}
            </Mono>
          </div>
        </div>
      )}

      <VisuallyHidden>
        <span role="status">{expired ? "The pairing code has expired." : ""}</span>
      </VisuallyHidden>
    </section>
  );
}
