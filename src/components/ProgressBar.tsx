// The plain progress line: gilt on a line track. Gilt is scoped to
// exactly this and the mastered heart (PRD §5.6).
export function ProgressBar({ fraction }: { fraction: number }) {
  const pct = Math.max(0, Math.min(1, fraction)) * 100;
  return (
    <div className="h-0.5 overflow-hidden rounded-[1px] bg-line">
      <div className="h-full bg-gilt" style={{ width: `${pct}%` }} />
    </div>
  );
}
