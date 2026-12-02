'use client';

// The signed-in catechism screens' sync state (TKL-1192): restore the /account
// session, pull the person's children, and run edits through CatechismSync so
// each one pulls first, shows at once, and is pushed until the server answers.
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';

import { restoreSession } from '@/lib/account/cognitoClient';
import type { PublicCognitoConfig } from '@/lib/account/config';
import { EditError, type CatechismModel } from '@/lib/sync/catechism';
import { CatechismSync, type EditPlan } from '@/lib/sync/catechismSync';
import { SyncError } from '@/lib/sync/client';
import { sessionTokenProvider } from '@/lib/sync/session';

export type Phase =
  | { kind: 'unavailable' }
  | { kind: 'loading' }
  | { kind: 'signedOut' }
  | { kind: 'error'; message: string }
  | { kind: 'ready' };

export type Notice =
  | { kind: 'pending'; message: string }
  | { kind: 'rejected'; message: string }
  | { kind: 'failed'; message: string };

export type SaveStatus = 'synced' | 'saving';

export interface EditResult {
  ok: boolean;
  /** For an edit refused before sending (a duplicate name): show it in the form. */
  formError?: string;
}

export function useCatechismSync(config: PublicCognitoConfig | null, syncUrl: string | null) {
  const [phase, setPhase] = useState<Phase>(config && syncUrl ? { kind: 'loading' } : { kind: 'unavailable' });
  const [model, setModel] = useState<CatechismModel | null>(null);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [saving, setSaving] = useState(0);
  const active = useRef(true);

  const sync = useMemo(
    () =>
      config && syncUrl
        ? new CatechismSync({
            url: syncUrl,
            // Built per call: the browser's localStorage doesn't exist while the page renders on the server.
            token: (forceRefresh) => sessionTokenProvider(config)(forceRefresh),
            isActive: () => active.current,
          })
        : null,
    [config, syncUrl],
  );

  const load = useCallback(async () => {
    if (!config || !sync) return;
    setPhase({ kind: 'loading' });
    if (!(await restoreSession(config))) {
      setPhase({ kind: 'signedOut' });
      return;
    }
    try {
      setModel(await sync.load());
      setPhase({ kind: 'ready' });
    } catch (err) {
      if (err instanceof SyncError && err.kind === 'unauthenticated') setPhase({ kind: 'signedOut' });
      else setPhase({ kind: 'error', message: err instanceof Error ? err.message : 'Your children could not be loaded.' });
    }
  }, [config, sync]);

  useEffect(() => {
    active.current = true;
    void load();
    return () => {
      active.current = false;
    };
  }, [load]);

  // Unsent changes: ask before the page closes, so nothing is lost silently.
  useEffect(() => {
    const warn = (event: BeforeUnloadEvent) => {
      if (sync && sync.unsent > 0) event.preventDefault();
    };
    window.addEventListener('beforeunload', warn);
    return () => window.removeEventListener('beforeunload', warn);
  }, [sync]);

  const edit = useCallback(
    async (plan: EditPlan, onDone?: (model: CatechismModel) => void): Promise<EditResult> => {
      if (!sync) return { ok: false };
      setSaving((n) => n + 1);
      setNotice(null);
      try {
        const outcome = await sync.edit(plan, {
          onOptimistic: (m) => {
            setModel(m);
            onDone?.(m);
          },
          onPending: (message) => setNotice({ kind: 'pending', message }),
        });
        if (!active.current) return { ok: false };
        setModel(outcome.model);
        if (outcome.message) {
          setNotice({ kind: 'rejected', message: outcome.message });
          return { ok: false };
        }
        setNotice(null);
        return { ok: true };
      } catch (err) {
        if (err instanceof EditError) return { ok: false, formError: err.message };
        if (err instanceof SyncError && err.kind === 'unauthenticated') {
          setPhase({ kind: 'signedOut' });
          return { ok: false };
        }
        // The pull before the edit failed: nothing was sent or changed.
        setNotice({
          kind: 'failed',
          message: `Couldn't reach your account, so ${plan.what} wasn't changed. Check your connection and try again.`,
        });
        return { ok: false };
      } finally {
        setSaving((n) => n - 1);
      }
    },
    [sync],
  );

  const retryNow = useCallback(() => sync?.retryNow(), [sync]);
  const status: SaveStatus = saving > 0 ? 'saving' : 'synced';
  return { phase, model, notice, status, load, edit, retryNow, dismissNotice: () => setNotice(null) };
}
