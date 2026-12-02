'use client';

// Small shared pieces of the signed-in catechism screens (TKL-1192).
import Link from 'next/link';

import type { SaveStatus } from './useCatechismSync';
import type { Notice } from './useCatechismSync';

export const EditIcon = () => (
  <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true">
    <path d="M4 20h4L19 9l-4-4L4 16z" />
  </svg>
);

export const PlusIcon = () => (
  <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
    <path d="M12 5v14M5 12h14" />
  </svg>
);

export const CheckIcon = () => (
  <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" aria-hidden="true">
    <path d="m5 12 5 5 9-10" />
  </svg>
);

export function KidAvatar({ name, index }: { name: string; index: number }) {
  return (
    <span className="cw-kid" style={{ background: `var(--cc-avatar-${index % 3})` }} aria-hidden="true">
      {name.slice(0, 1).toUpperCase()}
    </span>
  );
}

export function Synced({ status }: { status: SaveStatus }) {
  return (
    <span className={`cw-synced${status === 'saving' ? ' saving' : ''}`} role="status" data-testid="sync-status">
      <i />
      {status === 'saving' ? 'Saving…' : 'Synced'}
    </span>
  );
}

/** A pending or refused save, in the page (never only in a toast). */
export function NoticeBar({ notice, onRetry, onDismiss }: { notice: Notice | null; onRetry: () => void; onDismiss: () => void }) {
  if (!notice) return null;
  return (
    <div className="cw-err" role="alert" style={{ marginTop: 16 }} data-testid={`notice-${notice.kind}`}>
      <span>{notice.message}</span>
      {notice.kind === 'pending' ? (
        <button type="button" onClick={onRetry}>Retry now</button>
      ) : (
        <button type="button" onClick={onDismiss}>OK</button>
      )}
    </div>
  );
}

export function Unavailable() {
  return (
    <div className="cw cw-col" style={{ textAlign: 'center' }}>
      <div className="cw-caps">Catechism</div>
      <p className="cw-sub" style={{ marginTop: 16 }}>Catechizing on the web is coming soon.</p>
    </div>
  );
}

export function SignedOut() {
  return (
    <div className="cw cw-col" style={{ textAlign: 'center', paddingTop: 48 }} data-testid="catechism-signed-out">
      <div className="cw-caps">Catechism</div>
      <h1 className="cw-h-page">Sign in to catechize your children</h1>
      <p className="cw-sub" style={{ maxWidth: '26rem', margin: '12px auto 24px' }}>
        Your children and their catechism progress from the app, here on the web. Use the same email you use in the app.
      </p>
      <Link href="/account" className="cw-btn primary" style={{ minWidth: 220 }}>Sign in</Link>
    </div>
  );
}
