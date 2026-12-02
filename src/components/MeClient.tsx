'use client';

// /me (TKL-1190): the signed-in person's children and kept sermons, read from
// the AppSync sync store in the browser. Skeleton visuals; design comes later.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';

import { restoreSession } from '@/lib/account/cognitoClient';
import type { PublicCognitoConfig } from '@/lib/account/config';
import { pullAll, SyncError } from '@/lib/sync/client';
import { buildLibrary, LIBRARY_TABLES, type Library, type LibraryRows } from '@/lib/sync/library';
import { sessionTokenProvider } from '@/lib/sync/session';

interface MeClientProps {
  config: PublicCognitoConfig | null;
  syncUrl: string | null;
}

type State =
  | { kind: 'loading' }
  | { kind: 'signedOut' }
  | { kind: 'error'; message: string }
  | { kind: 'ready'; library: Library };

const formatServiceDate = (iso: string) => {
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return iso;
  // service_date is the Sunday at the app's local midnight, sent in UTC; read it back in local time.
  return date.toLocaleDateString(undefined, { year: 'numeric', month: 'long', day: 'numeric' });
};

export function MeClient({ config, syncUrl }: MeClientProps) {
  const [state, setState] = useState<State>({ kind: 'loading' });

  const load = useCallback(async () => {
    if (!config || !syncUrl) return;
    setState({ kind: 'loading' });
    const restored = await restoreSession(config);
    if (!restored) {
      setState({ kind: 'signedOut' });
      return;
    }
    const token = sessionTokenProvider(config);
    try {
      const pulled = await Promise.all(
        LIBRARY_TABLES.map(async (table) => [table, await pullAll(table, { url: syncUrl, token })] as const),
      );
      setState({ kind: 'ready', library: buildLibrary(Object.fromEntries(pulled) as LibraryRows) });
    } catch (err) {
      if (err instanceof SyncError && err.kind === 'unauthenticated') {
        setState({ kind: 'signedOut' });
        return;
      }
      setState({
        kind: 'error',
        message: err instanceof Error && err.message ? err.message : 'Your library could not be loaded.',
      });
    }
  }, [config, syncUrl]);

  useEffect(() => {
    // Loading state is already the initial state; load() sets the outcome once AppSync answers.
    void load();
  }, [load]);

  if (!config || !syncUrl) {
    return (
      <div className="px-5 pt-6 pb-10">
        <h1 className="heading-page text-center">Your library</h1>
        <p className="mt-6 text-center text-[14.5px] italic leading-relaxed text-ink-2">
          Your library is coming soon.
        </p>
      </div>
    );
  }

  return (
    <div className="px-5 pt-6 pb-10">
      <h1 className="heading-page text-center">Your library</h1>

      {state.kind === 'loading' && (
        <p className="mt-6 text-center text-[14.5px] italic text-ink-2" data-testid="me-loading">
          Loading your library…
        </p>
      )}

      {state.kind === 'signedOut' && (
        <p className="mt-6 text-center text-[14.5px] italic leading-relaxed text-ink-2" data-testid="me-signed-out">
          <Link href="/account" className="dotted-link text-ink">
            Sign in
          </Link>{' '}
          to see your children and kept sermons.
        </p>
      )}

      {state.kind === 'error' && (
        <div className="mt-6 text-center" data-testid="me-error">
          <p role="alert" className="text-[14.5px] italic text-ink-2">
            {state.message}
          </p>
          <button type="button" onClick={() => void load()} className="action-button mt-4 cursor-pointer">
            Retry
          </button>
        </div>
      )}

      {state.kind === 'ready' && state.library.isEmpty && (
        <p className="mt-6 text-center text-[14.5px] italic leading-relaxed text-ink-2" data-testid="me-empty">
          Nothing here yet.{' '}
          <Link href="/me/catechism?add=1" className="dotted-link text-ink">
            Add a child
          </Link>
          , or open the app to keep a sermon.
        </p>
      )}

      {state.kind === 'ready' && !state.library.isEmpty && (
        <div className="mx-auto mt-6 max-w-md space-y-8">
          <section>
            <div className="flex items-baseline justify-between">
              <h2 className="label-caps text-[10px] text-ink-3">Children</h2>
              <Link href="/me/catechism" className="dotted-link text-[13px] text-ink-2" data-testid="me-catechism-link">
                {state.library.children.length === 0 ? 'Add a child' : 'Catechism'}
              </Link>
            </div>
            {state.library.children.length === 0 ? (
              <p className="mt-2 text-[14px] italic text-ink-2">No children yet.</p>
            ) : (
              <ul className="mt-2 divide-y divide-line border-y border-line" data-testid="me-children">
                {state.library.children.map((child) => (
                  <li key={child.id} className="py-3">
                    <Link href={`/me/catechism/${child.id}`} className="block no-underline">
                      <div className="font-body text-[16px] text-ink">{child.name}</div>
                      <div className="text-[13px] italic text-ink-2">
                        {child.catechismTitle} · Question {child.currentQuestion}
                      </div>
                    </Link>
                  </li>
                ))}
              </ul>
            )}
          </section>

          <section>
            <h2 className="label-caps text-[10px] text-ink-3">Kept sermons</h2>
            {state.library.sermons.length === 0 ? (
              <p className="mt-2 text-[14px] italic text-ink-2">No kept sermons yet.</p>
            ) : (
              <ul className="mt-2 divide-y divide-line border-y border-line" data-testid="me-sermons">
                {state.library.sermons.map((sermon) => (
                  <li key={sermon.id} className="py-3">
                    <div className="text-[12px] text-ink-3">{formatServiceDate(sermon.serviceDate)}</div>
                    <div className="font-body text-[16px] text-ink">{sermon.title}</div>
                    <div className="text-[13px] italic text-ink-2">
                      {sermon.cardCount} {sermon.cardCount === 1 ? 'card' : 'cards'}
                    </div>
                  </li>
                ))}
              </ul>
            )}
          </section>
        </div>
      )}
    </div>
  );
}
