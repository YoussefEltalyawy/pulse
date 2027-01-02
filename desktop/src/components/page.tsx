import React, { useState } from "react";
import { PlayCircle } from "./ui";

export function Page({
  tint,
  title,
  onPlay,
  playing,
  children,
  className = "",
}: {
  tint: string;
  title?: string;
  onPlay?: () => void;
  playing?: boolean;
  children: React.ReactNode;
  className?: string;
}) {
  const [y, setY] = useState(0);
  const barOpacity = Math.max(0, Math.min(1, (y - 120) / 120));
  const contentOn = y > 260;
  // past this point the bar no longer changes, so scrolling on costs nothing
  const scrolled = (top: number) => setY(Math.min(300, Math.round(top / 6) * 6));
  return (
    <div className={`main-scroll scroll ${className}`} onScroll={(e) => scrolled(e.currentTarget.scrollTop)}>
      <div
        className="sticky-bar"
        style={{ backgroundColor: `color-mix(in srgb, ${tint} 62%, #000)`, opacity: barOpacity, pointerEvents: barOpacity > 0.5 ? "auto" : "none" }}
      >
        <div className={`sticky-content ${contentOn ? "on" : ""}`}>
          {onPlay && <PlayCircle size={48} playing={playing} onClick={onPlay} />}
          {title && (
            <span className="sticky-title" dir="auto">
              {title}
            </span>
          )}
        </div>
      </div>
      {children}
      <div style={{ height: 32 }} />
    </div>
  );
}

function titleSize(t: string): string {
  if (t.length <= 12) return "clamp(48px, 7vw, 96px)";
  if (t.length <= 24) return "clamp(40px, 5.4vw, 72px)";
  if (t.length <= 40) return "clamp(32px, 4vw, 52px)";
  return "clamp(28px, 3vw, 40px)";
}

export function Hero({
  tint,
  art,
  label,
  title,
  meta,
  onTitleClick,
  backdrop,
  edit,
}: {
  tint: string;
  art?: React.ReactNode;
  label?: string;
  /** Shown in place of the title, e.g. while renaming. */
  edit?: React.ReactNode;
  title: string;
  meta?: React.ReactNode;
  onTitleClick?: () => void;
  backdrop?: string | null;
}) {
  return (
    <header className={`hero ${backdrop ? "with-backdrop" : ""}`} style={{ backgroundColor: tint, "--tint": tint } as React.CSSProperties}>
      {backdrop && <div className="hero-backdrop" style={{ backgroundImage: `url("${backdrop}")` }} />}
      <div className="hero-shade" />
      {art && <div className="hero-art">{art}</div>}
      <div className="hero-text">
        {label && <span className="hero-label">{label}</span>}
        {edit || (
          <h1 className={`hero-title ${onTitleClick ? "link" : ""}`} style={{ fontSize: titleSize(title) }} onClick={onTitleClick} dir="auto">
            {title}
          </h1>
        )}
        {meta && <div className="hero-meta">{meta}</div>}
      </div>
    </header>
  );
}

export function PageBody({ tint, children }: { tint: string; children: React.ReactNode }) {
  return (
    <div className="page-body">
      <div className="page-body-tint" style={{ backgroundColor: tint }} />
      <div className="page-body-inner">{children}</div>
    </div>
  );
}

export function ActionBar({ children }: { children: React.ReactNode }) {
  return <div className="action-bar">{children}</div>;
}
