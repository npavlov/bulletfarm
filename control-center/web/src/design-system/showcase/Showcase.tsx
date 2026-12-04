import type { MouseEvent } from "react";
import { Link, Logo, ThemeToggle, ToastProvider } from "..";
import styles from "./Showcase.module.css";
import { specimens } from "./specimens";

function slug(name: string): string {
  return name.toLowerCase().replace(/[^a-z0-9]+/g, "-");
}

/** Every component of the design system, each in a Night and a Day scope side by side. */
export function Showcase() {
  return (
    <ToastProvider>
      <div className={styles.page}>
        <div className={styles.top}>
          <Logo variant="lockup" scale={2} />
          <ThemeToggle size="md" />
        </div>
        <p className={styles.intro}>
          The Bullet Farm design system. Each component is shown in the Night theme and the Day theme. The toggle
          switches the page around them. See also{" "}
          <Link href="#/showcase/screen">a whole screen built from these components</Link>, <Link href="#/features">features</Link>, <Link href="#/agents">agents</Link>, <Link href="#/automatizations">automatizations</Link>, <Link href="#/guzzoline">Guzzoline</Link>, <Link href="#/settings/network">network settings</Link> and <Link href="#/settings/maintenance">maintenance</Link>
          .
        </p>
        <nav aria-label="Components">
          <ul className={styles.toc}>
            {specimens.map((s) => (
              <li key={s.name}>
                <Link href="#/showcase" onClick={(event) => jumpTo(event, slug(s.name))}>
                  {s.name}
                </Link>
              </li>
            ))}
          </ul>
        </nav>
        {specimens.map((specimen) => (
          <section key={specimen.name} id={slug(specimen.name)} className={styles.section} aria-labelledby={`${slug(specimen.name)}-name`}>
            <h2 id={`${slug(specimen.name)}-name`} className={styles.name}>
              {specimen.name}
            </h2>
            <p className={styles.note}>{specimen.note}</p>
            <div className={styles.pair}>
              {(["dark", "light"] as const).map((theme) => (
                <div key={theme} className={styles.frame} data-theme={theme}>
                  <span className={styles.frameName}>{theme === "dark" ? "Night" : "Day"}</span>
                  {specimen.render()}
                </div>
              ))}
            </div>
          </section>
        ))}
      </div>
    </ToastProvider>
  );
}

// The hash holds the route, so section links scroll and move focus instead of navigating.
function jumpTo(event: MouseEvent, id: string) {
  event.preventDefault();
  const heading = document.getElementById(id)?.querySelector("h2");
  if (!heading) return;
  heading.setAttribute("tabindex", "-1");
  heading.scrollIntoView({ block: "start" });
  heading.focus({ preventScroll: true });
}
